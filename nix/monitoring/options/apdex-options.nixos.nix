{ lib, ... }:
{
  options.threshold = lib.mkOption {
    type = lib.types.addCheck lib.types.number (seconds: seconds > 0);
    default = 4;
    example = 0.5;
    description = ''
      Apdex target in seconds (nginx request time): requests up to this are satisfied, up to 4x
      tolerated, slower ones and 5xx responses frustrated. Both limits are added as latency histogram buckets.
    '';
  };
}
