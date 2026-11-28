# Local LLM stack — gated by `modules/llm/` and the on-demand model services.
{ mkBool, ... }:
{
  options.features.llm.enable = mkBool "enable local LLM stack (Ollama, local-ai)" false;
}
