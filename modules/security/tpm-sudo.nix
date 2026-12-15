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

# Add the printed `ecdsa-sha2-nistp256 …` line to
# features.security.tpmSudo.authorizedKeys in the host config (one string per
# key). The module writes it to the dedicated
# /etc/ssh/tpm_sudo_authorized_keys.d/<main user> and forces
# pam_ssh_agent_auth to read only that path, so ordinary SSH login keys never
# authorize sudo. Rebuild, then re-login.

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
let
  cfg = config.features.security.tpmSudo;
  mainUser = config.lib.neg.mainUser;
  authorizedKeysFile = "/etc/ssh/tpm_sudo_authorized_keys.d/%u";
  loginKeys = (config.users.main or { }).opensshAuthorizedKeys or [ ];
in
{
  config = lib.mkIf (config.lib.neg.enabled "security.tpmSudo") {
    assertions = [
      {
        assertion = cfg.authorizedKeys != [ ];
        message = "features.security.tpmSudo.enable requires features.security.tpmSudo.authorizedKeys to list the public key printed by ssh-keygen -D";
      }
      {
        assertion = !(builtins.any (key: builtins.elem key loginKeys) cfg.authorizedKeys);
        message = "features.security.tpmSudo.authorizedKeys must contain TPM-backed keys only, not ordinary SSH login keys from users.main.opensshAuthorizedKeys";
      }
    ];

    # Dedicated root-owned file for TPM keys only. Ordinary login keys stay in
    # /etc/ssh/authorized_keys.d/* and cannot authorize sudo through this path.
    environment.etc."ssh/tpm_sudo_authorized_keys.d/${mainUser}" = {
      text = lib.concatStringsSep "\n" cfg.authorizedKeys + "\n";
      mode = "0444";
    };

    # TPM2 stack + tpm2-pkcs11 store. The default udev rule hands /dev/tpmrm0 to
    # root:tss; the main user is in `tss` (modules/system/users.nix).
    security.tpm2 = {
      enable = true;
      pkcs11.enable = true;
      tctiEnvironment.enable = true; # TPM2TOOLS_TCTI / TPM2_PKCS11_TCTI → device:/dev/tpmrm0
    };

    # sudo via the SSH agent. Enabling sshAgentAuth also injects
    # `Defaults env_keep+=SSH_AUTH_SOCK` into sudoers (nixpkgs). mkForce keeps
    # the host's sudo_authorized_keys.d list and login keys out of this path.
    security.pam.sshAgentAuth = {
      enable = true;
      authorizedKeysFiles = lib.mkForce [ authorizedKeysFile ];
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
