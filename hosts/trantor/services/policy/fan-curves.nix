# Quiet fan profile data for hosts/trantor/services/policy.nix: the CPU and GPU
# curves the nct6775/amdgpu fancontrol units are generated from.
{
  autoFancontrol = {
    enable = true;
    # Quiet at idle, ramp under load, capped below full speed for noise
    minTemp = 62; # °C
    maxTemp = 75; # °C
    minPwm = 64; # ~25%
    maxPwm = 178; # ~70%
    allowStop = false;
    gpuPwmChannels = [ ]; # case fans follow CPU temperature
  };

  gpuFancontrol = {
    enable = true;
  };
}
