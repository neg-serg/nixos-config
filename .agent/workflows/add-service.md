______________________________________________________________________

## description: Add new systemd service

# Add Systemd Service

## System Service

```nix
systemd.services.my-service = {
  description = "My Custom Service";
  wantedBy = [ "multi-user.target" ];
  after = [ "network.target" ];
  
  serviceConfig = {
    Type = "simple";
    ExecStart = "${pkgs.neg.my-package}/bin/my-binary";
    Restart = "on-failure";
    RestartSec = 5;
    User = "my-user";
    Group = "my-group";
  };
};
```

## User Service

Use the module-shaped helper for `systemd.user.services`; it returns the unit definition and applies
scheduling/service defaults from the preset table. Caller `serviceConfig` keys win over preset
defaults.

```nix
systemd.user.services.my-service = config.lib.neg.systemdUser.mkUserService {
  description = "My User Service";
  presets = [ "defaultWanted" "restartOnFailure" ];
  serviceConfig.ExecStart = "${pkgs.neg.my-package}/bin/my-binary";
};
```

`mkUnitFromPresets` is the lower-level scheduling fragment used by the helper; it does not create a
module-shaped unit. For a login oneshot, use `mkUserOneshot { description = "…"; script = "…"; }`.

## Timer Service

```nix
systemd.timers.my-timer = {
  wantedBy = [ "timers.target" ];
  timerConfig = {
    OnCalendar = "daily";
    Persistent = true;
  };
};

systemd.services.my-timer = {
  serviceConfig.ExecStart = "${pkgs.script}/bin/script";
};
```

## Control

```bash
# Start
sudo systemctl start my-service

# Enable
sudo systemctl enable my-service

# Logs
journalctl -u my-service -f
```

## User Services

```bash
systemctl --user start my-service
systemctl --user status my-service
journalctl --user -u my-service
```
