##
# Module: system/net/ssh
# Purpose: OpenSSH client basics (agent, PKCS#11).
# Key options: none.
# Dependencies: pkgs.openssh, pkgs.tpm2-pkcs11 (security.tpmSudo).
{
  pkgs,
  config,
  lib,
  ...
}:
{
  programs = {
    ssh = {
      package = pkgs.openssh; # Implementation of the SSH protocol
      startAgent = true;
      # PKCS#11 providers allowed via `ssh-add -s` (ssh-agent -P whitelist):
      # only the TPM2 store, and only when TPM-backed sudo is enabled.
      agentPKCS11Whitelist = lib.mkIf (config.lib.neg.enabled "security.tpmSudo") "${lib.getLib pkgs.tpm2-pkcs11}/lib/libtpm2_pkcs11.so";
    };
  };

  # `programs.ssh.startAgent` brings the agent up empty, so `ssh-add -l` listed
  # no identities and every client that relies on the agent instead of an
  # explicit IdentityFile started from zero. The login key carries no
  # passphrase, so loading it needs no askpass helper: a login oneshot adds it
  # to the socket startAgent creates at %t/ssh-agent. greeter has no key, hence
  # the path condition instead of a unit that fails on its sessions.
  systemd.user.services.ssh-add-login-key = config.lib.neg.systemdUser.mkUserService {
    description = "Load the login SSH key into ssh-agent";
    presets = [
      "defaultWanted"
      "oneshot"
    ];
    unitConfig.ConditionPathExists = "%h/.ssh/id_ed25519";
    after = [ "ssh-agent.service" ];
    requires = [ "ssh-agent.service" ];
    environment.SSH_AUTH_SOCK = "%t/ssh-agent";
    serviceConfig.ExecStart = "${pkgs.openssh}/bin/ssh-add %h/.ssh/id_ed25519";
  };
}
