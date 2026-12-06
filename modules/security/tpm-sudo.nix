# TPM-sudo: passwordless sudo with a non-exportable key in the TPM.
#   sudo → pam_ssh_agent_auth → ssh-agent → tpm2-pkcs11 → TPM signs → ok
# Gated on features.security.tpmSudo.enable (default false, off on trantor).
# Enable AMD fTPM in UEFI (Advanced → AMD fTPM configuration → TPM Device
# Selection → Firmware TPM) BEFORE the flag: otherwise boot stalls waiting for
# the tpmrm device.

# Check first: `ls -l /dev/tpmrm0` (root:tss 0660) and `groups | grep tss`;
# `tpm2_getrandom 8` proves the TPM answers.

# One-time setup with empty PINs — that is what "no manual steps" means:
#   tpm2_ptool init
#   tpm2_ptool addtoken --pid=1 --label=ssh --userpin= --sopin=
#   tpm2_ptool addkey --label=ssh --userpin= --algorithm=ecc256
#   ssh-keygen -D /run/current-system/sw/lib/libtpm2_pkcs11.so

# Append the printed `ecdsa-sha2-nistp256 …` line to
# /etc/ssh/authorized_keys.d/neg (root:root, 0644 — a file in the home directory
# is a hole, nixpkgs#31611), then re-login.

# Verify: `sudo -k && sudo true` asks no password and `ssh-add -l` lists the
# key; `tpm2-ssh-add.service` loads it after login, so a manual `ssh-add -s` is
# not needed. Rollback: set the flag false and `just switch-sudo` — the modules
# are blacklisted again, /dev/tpmrm0 disappears, sudo asks for a password.

# The key never leaves the TPM, so it cannot be stolen. An empty PIN means the
# TPM signs for any process in the `tss` group (i.e. for `neg`): it protects
# against key theft, not against abuse from your own session — like any
# passwordless sudo. A real PIN makes `ssh-add -s` prompt once per session and
# defeats the login auto-load.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf (config.lib.neg.enabled "security.tpmSudo") {
    # TPM2 stack + tpm2-pkcs11 store. The default udev rule hands /dev/tpmrm0 to
    # root:tss; the main user is in `tss` (modules/system/users.nix).
    security.tpm2 = {
      enable = true;
      pkcs11.enable = true;
      tctiEnvironment.enable = true; # TPM2TOOLS_TCTI / TPM2_PKCS11_TCTI → device:/dev/tpmrm0
    };

    # sudo via the SSH agent. Enabling sshAgentAuth also injects
    # `Defaults env_keep+=SSH_AUTH_SOCK` into sudoers (nixpkgs).
    security.pam.sshAgentAuth = {
      enable = true;
      # Root-owned, keyed by the INVOKING user (%u → neg); never a user-writable
      # path (nixpkgs#31611). The key's public part goes in
      # /etc/ssh/authorized_keys.d/neg (see the header).
      authorizedKeysFiles = [ "/etc/ssh/authorized_keys.d/%u" ];
    };
    security.pam.services.sudo.sshAgentAuth = true;

    # Auto-load the key at login so `sudo` needs no interaction. The agent comes
    # from programs.ssh.startAgent and its socket is %t/ssh-agent.
    systemd.user.services.tpm2-ssh-add = {
      description = "Load the TPM2-backed SSH key into ssh-agent";
      wantedBy = [ "default.target" ];
      after = [ "ssh-agent.service" ];
      requires = [ "ssh-agent.service" ];
      serviceConfig = {
        Type = "oneshot";
        Environment = "SSH_AUTH_SOCK=%t/ssh-agent";
        ExecStart = "${pkgs.openssh}/bin/ssh-add -s ${lib.getLib pkgs.tpm2-pkcs11}/lib/libtpm2_pkcs11.so";
      };
    };
  };
}
