{ mkBool, ... }:
{
  # Freedesktop Trash: entries older than 30 days go away on their own.
  options.features.trashCleanup.enable = mkBool "auto-empty Trash entries older than 30 days" true;
}
