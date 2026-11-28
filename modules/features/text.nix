# Text features — reading, text manipulation, notes and WordCraft.
#
# Declared here, not in `misc.nix`: the owning domain is `modules/text/`, and a
# flag file named after its domain is what makes it findable from either side.
{ mkBool, ... }:
{
  options.features.text = {
    read.enable = mkBool "enable reading stack (CLI/GUI viewers, OCR, Recoll)" true;
    manipulate.enable = mkBool "enable text/markup manipulation CLI tools (jq/yq/pup)" true;
    notes.enable = mkBool "enable notes tooling (zk CLI)" true;
    wordcraft.enable = mkBool "enable WordCraft word processor (Word-style GUI + docx/odt/rtf CLI)" false;
  };
}
