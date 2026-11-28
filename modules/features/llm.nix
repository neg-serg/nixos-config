# Local LLM stack — gated by `modules/llm/` and the on-demand model services.
#
# The flag lives next to its domain rather than in `misc.nix`, where it used to
# sit: `enabled "llm"` was findable from the module, the declaration was not.
{ mkBool, ... }:
{
  options.features.llm.enable = mkBool "enable local LLM stack (Ollama, local-ai)" false;
}
