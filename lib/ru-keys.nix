# ru-keys.nix — single source of truth for the Russian-layout (ЙЦУКЕН) hotkey
# problem.
#
# Physical letter keys of the US (qwerty) layout produce Cyrillic chars under
# the ru layout. Apps that match hotkeys by the produced char break under ru;
# the fix is to bind the Cyrillic counterpart of every latin key. All per-app
# duplicate blocks MUST be generated from this table — hand-written duplicates
# are a bug, because they silently desync from the latin binds.
#
# kitty is the exception: its own `map --allow-fallback=shifted,ascii` matches
# the base-layout key for non-ASCII events (see files/kitty/key.conf), so it
# carries no duplicates and no generator here.
#
# Mechanics and the per-app coverage matrix live in the generators below;
# kitty is the exception (see its comment above).
#
# Pure file: no config/flake dependencies. Exposed to modules via specialArgs.neg
# (lib/neg-helpers.nix) and unit-tested by flake/checks/ru-keys.nix ("ru-keys" check).
let
  # Latin key → char the ru layout produces for the same physical key.
  # Lowercase letters + the punctuation keys that move in ЙЦУКЕН.
  latinToRu = {
    q = "й";
    w = "ц";
    e = "у";
    r = "к";
    t = "е";
    y = "н";
    u = "г";
    i = "ш";
    o = "щ";
    p = "з";
    "[" = "х";
    "]" = "ъ";
    a = "ф";
    s = "ы";
    d = "в";
    f = "а";
    g = "п";
    h = "р";
    j = "о";
    k = "л";
    l = "д";
    ";" = "ж";
    "'" = "э";
    z = "я";
    x = "ч";
    c = "с";
    v = "м";
    b = "и";
    n = "т";
    m = "ь";
    "," = "б";
    "." = "ю";
    "/" = ".";
    "`" = "ё";
  };

  # Shifted latin key → shifted Cyrillic char.
  latinToRuUpper = {
    Q = "Й";
    W = "Ц";
    E = "У";
    R = "К";
    T = "Е";
    Y = "Н";
    U = "Г";
    I = "Ш";
    O = "Щ";
    P = "З";
    "{" = "Х";
    "}" = "Ъ";
    A = "Ф";
    S = "Ы";
    D = "В";
    F = "А";
    G = "П";
    H = "Р";
    J = "О";
    K = "Л";
    L = "Д";
    ":" = "Ж";
    "\"" = "Э";
    Z = "Я";
    X = "Ч";
    C = "С";
    V = "М";
    B = "И";
    N = "Т";
    M = "Ь";
    "<" = "Б";
    ">" = "Ю";
    "?" = ",";
    "~" = "Ё";
  };

  # ru counterpart of a latin key, or null when the key has none (digits,
  # space, keys outside the table).
  toRu = k: latinToRu.${k} or latinToRuUpper.${k} or null;

  # Map a list of single-char keys (yazi on=[...])
  # to their ru counterparts. Keys without a counterpart (digits) are dropped.
  mkRuKeys = keys: builtins.filter (k: k != null) (map toRu keys);

  # vim/neovim langmap: "ru;latin" pairs, ru side first (typing ru chars acts
  # as latin keys). Order and escaping match lua/00-settings.lua in the
  # nvim-config checkout (~/.local/src/nix/nvim-config), which langmapper.nvim
  # generates — the generator must reproduce it exactly.
  langmapEn = [
    "`"
    "q"
    "w"
    "e"
    "r"
    "t"
    "y"
    "u"
    "i"
    "o"
    "p"
    "["
    "]"
    "a"
    "s"
    "d"
    "f"
    "g"
    "h"
    "j"
    "k"
    "l"
    ";"
    "'"
    "z"
    "x"
    "c"
    "v"
    "b"
    "n"
    "m"
  ];
  langmapEnShift = [
    "~"
    "Q"
    "W"
    "E"
    "R"
    "T"
    "Y"
    "U"
    "I"
    "O"
    "P"
    "{"
    "}"
    "A"
    "S"
    "D"
    "F"
    "G"
    "H"
    "J"
    "K"
    "L"
    ":"
    "\""
    "Z"
    "X"
    "C"
    "V"
    "B"
    "N"
    "M"
    "<"
    ">"
  ];

  # vim escape for langmap values: backslash before each of ;,. "|\
  vimEscape =
    s:
    builtins.replaceStrings [ ";" "," "." "\"" "|" "\\" ] [ "\\;" "\\," "\\." "\\\"" "\\|" "\\\\" ] s;

  mkLangmap = builtins.concatStringsSep "," [
    "${vimEscape (builtins.concatStringsSep "" (map toRu langmapEnShift))};${vimEscape (builtins.concatStringsSep "" langmapEnShift)}"
    "${vimEscape (builtins.concatStringsSep "" (map toRu langmapEn))};${vimEscape (builtins.concatStringsSep "" langmapEn)}"
  ];
in
{
  inherit
    latinToRu
    latinToRuUpper
    toRu
    mkRuKeys
    mkLangmap
    ;
}
