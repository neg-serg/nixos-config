{
  inputs,
  pkgs,
  ...
}:
{
  # The page the unit serves is the application's built artifact, not the
  # working copy: the diary's own flake builds it and `.tack/pins.lock.json`
  # decides which revision is live (a local git pin, because the repository
  # carries personal entries and is not published).
  #
  # The write-in queue is not set here: it keeps its default — the checkout's
  # `build/pending.js` — so the recorders (terminal, Vicinae, dictation) keep
  # appending where they always did, and the page merges the queue on load.
  services.auraDiary.site = inputs.emotion-diary.packages.${pkgs.stdenv.hostPlatform.system}.site;
}
