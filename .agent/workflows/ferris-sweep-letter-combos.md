# Ferris Sweep Letter Combos

## Goal

Add ordinary-key 2/3/4-key combos to the Ferris Sweep Wellum QMK keymap. The combos must not use
thumb keys or modifiers and must produce the same host action in the US and RU XKB layouts.

This is a worker procedure, not permission to flash firmware or deploy the host. Ask before those
steps.

## Constraints

- Use only the 30 non-thumb positions in `LAYOUT_split_3x5_2`.
- Detect chords in QMK, not through host-side letter-only Hyprland bindings.
- Start with the six-combo starter set below. Do not enable the whole candidate pool at once.
- Keep `Z` and `/` out of the starter set: they are Shift mod-taps in the current keymap.
- Do not change the thumb keys, the existing mod-tap policy, or the layout-switching mechanism.
- Keep `kb_layout = "us,ru"` and `resolve_binds_by_sym = false`.
- Do not commit an experiment directly to `main`: a clean commit on `main` is a deploy request.
- Do not flash firmware or activate a new NixOS generation without explicit approval.

Allowed implementation files:

- `~/.local/src/nix/wellum/keymap/rules.mk`
- `~/.local/src/nix/wellum/keymap/keymap.c`
- `~/.local/src/nix/wellum/keymap/config.h` only if timing changes are needed
- `files/gui/hypr/hyprland.lua` for F-key handling and host actions

The keymap, the flasher and the QMK devshell live in their own repository at
`~/.local/src/nix/wellum` (see `tooling/README.md`); the host keeps the QMK udev rules and the
`plugdev` group.

## Verified Starting Point

- The Sweep has 34 keys and uses `LAYOUT_split_3x5_2`; see
  `~/.local/src/nix/wellum/keymap/README.md:12-17`.

- The base layer maps the letter positions as expected; see `keymap.c:58-62`.

- `Z` is `Z_SFT = LSFT_T(KC_Z)` and `/` is `SLSH_SFT = RSFT_T(KC_SLSH)`; see `keymap.c:16-18,61`.

- `rules.mk` currently has no `COMBO_ENABLE` entry.

- `config.h` currently sets `TAPPING_TERM`, `PERMISSIVE_HOLD`, and `CHORDAL_HOLD`. The 200 ms
  `TAPPING_TERM` does not set the combo timing window.

- Hyprland currently has `kb_options = ""` in `files/gui/hypr/hyprland.lua:274-280`.

- The pinned `xkeyboard-config` version is 2.49, verified with:

  ```bash
  nix eval --raw .#nixosConfigurations.trantor.pkgs.xkeyboard-config.version --option substitute false
  ```

- No explicit F13-F24 Hyprland bindings were found in the current repository.

## Position Notation

The documentation uses physical US QWERTY labels, not characters produced by the active XKB group:

```text
Q W E R T       Y U I O P
A S D F G       H J K L ;
Z X C V B       N M , . /
```

The starter set and preferred pool exclude both outer bottom positions, so their effective matrix
is:

```text
Q W E R T       Y U I O P
A S D F G       H J K L ;
  X C V B       N M , .
```

For the US-to-RU physical-key mapping, use `lib/ru-keys.nix:20-56` as the source of truth. Do not
hand-copy a second mapping into QMK or documentation.

## Finger and Reach Rules

The following finger order corresponds to the printed QWERTY matrix. `P` means pinky, `R` ring, `M`
middle, and `I` index:

```text
Left hand:          Right hand:
P R M I I           I I M R P
```

The fourth and inner columns on each half are both index-finger territory. A chord occupying both
positions normally requires an index-finger rocker or alternate fingering. This is not inherently
bad on a low-profile board, but it is a different technique and needs a separate physical test.

The baseline excludes same-finger pairs. An index-finger rocker is allowed only as a conditional
candidate when every constituent RU pair passes the stricter frequency filter documented below. This
exception is position-specific and must not be generalized to `F+G`, `H+J`, `N+M`, or other
same-finger shapes without a new RU check.

Apply the ergonomic filters in this order:

1. Reject thumb keys, mod-tap keys, and same-finger pairs not explicitly approved as conditional
   index-finger rockers.
1. For this baseline, keep every chord on one horizontal row. This is a deliberate simplification,
   not a claim that every vertical or diagonal chord is inherently uncomfortable.
1. For frequent actions, prefer compact home-row positions and index, middle, or ring fingers.
1. Use a two-handed chord when it avoids a wide one-handed span. Do not assume that two hands are
   always better: the cited desktop result directly favors compact one-handed two-letter chords.
1. Move pinky-heavy, wide-span, top-row, and finger-repositioning candidates to reserve.
1. Prefer symmetric or near-symmetric two-handed shapes for four-key candidates.
1. Do not require a long static hold for a frequent action. Prefer a momentary trigger that starts a
   toggle or mode over sustaining a strained chord.

Evaluate comfort with the actual Sweep variant, keycaps, switch spacing, and tenting angle. A shape
that is easy on a flat Choc board may be different on an MX or tented board. Hand dominance and
existing pain also matter; mirrored candidates are not guaranteed to feel identical.

## Implementation

### 1. Use the Starter Set

The starter set covers two, three, and four keys, punctuation-bearing combos, and overlapping combos
without introducing mod-tap keys.

| Physical chord | QMK output | What it tests                        |
| -------------- | ---------- | ------------------------------------ |
| `F+J`          | `KC_F13`   | Basic two-key chord                  |
| `S+F+J`        | `KC_F14`   | Longer overlap above `F+J`           |
| `X+C`          | `KC_F15`   | Bottom-row two-key chord             |
| `X+C+V`        | `KC_F16`   | One-handed three-key overlap         |
| `M+,+.`        | `KC_F17`   | One-handed punctuation-bearing chord |
| `X+C+,+.`      | `KC_F18`   | Two-handed four-key overlap          |

These outputs are only transport keycodes. Assign their meanings in Hyprland after the transport
tests pass.

### 2. Enable QMK Combos

Add this line to `~/.local/src/nix/wellum/keymap/rules.mk` without removing existing entries:

```make
COMBO_ENABLE = yes
```

### 3. Add the Combo Definitions

Add the following at file scope in `keymap.c`, after the `keymaps` array. All starter keys are plain
keycodes on `_DEF`, so no mod-tap keycode is needed here.

```c
enum combos {
    CMB_FJ_F13,
    CMB_SFJ_F14,
    CMB_XC_F15,
    CMB_XCV_F16,
    CMB_M_COMM_DOT_F17,
    CMB_XC_COMM_DOT_F18,
};

const uint16_t PROGMEM cmb_fj_f13[] = {KC_F, KC_J, COMBO_END};
const uint16_t PROGMEM cmb_sfj_f14[] = {KC_S, KC_F, KC_J, COMBO_END};
const uint16_t PROGMEM cmb_xc_f15[] = {KC_X, KC_C, COMBO_END};
const uint16_t PROGMEM cmb_xcv_f16[] = {KC_X, KC_C, KC_V, COMBO_END};
const uint16_t PROGMEM cmb_m_comm_dot_f17[] = {KC_M, KC_COMM, KC_DOT, COMBO_END};
const uint16_t PROGMEM cmb_xc_comm_dot_f18[] = {KC_X, KC_C, KC_COMM, KC_DOT, COMBO_END};

combo_t key_combos[] = {
    [CMB_FJ_F13] = COMBO(cmb_fj_f13, KC_F13),
    [CMB_SFJ_F14] = COMBO(cmb_sfj_f14, KC_F14),
    [CMB_XC_F15] = COMBO(cmb_xc_f15, KC_F15),
    [CMB_XCV_F16] = COMBO(cmb_xcv_f16, KC_F16),
    [CMB_M_COMM_DOT_F17] = COMBO(cmb_m_comm_dot_f17, KC_F17),
    [CMB_XC_COMM_DOT_F18] = COMBO(cmb_xc_comm_dot_f18, KC_F18),
};
```

Do not add `KC_Z` or `KC_SLSH` to another combo as a substitute for the current mod-taps. If a later
change intentionally uses those positions, its combo array must contain `Z_SFT` or `SLSH_SFT`,
respectively, and the mod-tap interaction needs separate tests.

### 4. Keep the Initial Timing Simple

For the first build:

- Leave `COMBO_TERM` unset, which selects the QMK default of 50 ms.
- Do not change `TAPPING_TERM`; it belongs to the existing mod-tap behavior.
- Do not add per-combo timing hooks yet.

QMK normally restarts the combo timer on each subsequent key press. If normal typing causes false
positives, test this opt-in setting in `config.h`:

```c
#define COMBO_STRICT_TIMER
```

With the strict timer, the whole chord must fit inside one window measured from the first key press.
This reduces misfires but can make fast consecutive combos harder to enter. Change only one timing
variable at a time and rerun the complete test matrix.

### 5. Configure F13-F24 as Ordinary XKB Function Keys

Sending `KC_F13` removes dependence on printable US/RU characters, but it does not bypass XKB.
Hyprland's documentation notes that the default XKB mapping exposes F13-F24 through XF86 keysyms. To
bind the ordinary F13-F24 keysyms, change the existing empty `input.kb_options` value in
`files/gui/hypr/hyprland.lua` to:

```lua
kb_options = "fkeys:basic_13-24",
```

The pinned xkeyboard-config 2.49 satisfies the documented minimum version of 2.43. If other options
are added later, preserve them in the XKB option list rather than silently replacing them.

Leave these existing settings unchanged:

```lua
kb_layout = "us,ru",
resolve_binds_by_sym = false,
```

### 6. Add Host Actions Only After Transport Tests

Current Hyprland Lua syntax is:

```lua
hl.bind("F13", hl.dsp.focus({ workspace = "previous" }))
```

Replace the example dispatcher with the intended action. Add one binding per used F-key and avoid
assigning the same F-key twice.

Useful inspection command after the host configuration is active:

```bash
hyprctl binds
```

### 7. Validate and Build

Run the repository checks for the documentation and host configuration:

```bash
just fmt
just lint
just check
```

Build the firmware without flashing it:

```bash
just wellum-build
```

Stop on a failed check or build. Report the failing command and the relevant error instead of
flashing an unverified image.

For a host configuration change, build the toplevel before requesting activation:

```bash
rom build .#nixosConfigurations.trantor.config.system.build.toplevel -- --out-link result
```

Ask before running `just agent-switch "$(readlink -f result)"`. Ask separately before flashing the
keyboard.

### 8. Flash Only After Approval

For the default RP2040 target, the repository's flashing entry point is:

```bash
just wellum
```

For an AVR Pro Micro or Elite-C target, use the documented `just wellum-avr` path. Follow the
bootloader prompts for both halves. Do not substitute an ad-hoc QMK checkout or a different keymap
directory.

## Acceptance Tests

Record actual observations, not only a successful build. A build proves compilation, not combo
behavior.

### A. XKB Transport

1. Open `wev` in a US-layout window.
1. Press `F+J` simultaneously.
1. Confirm one F13 press/release sequence and no emitted `F` or `J`.
1. Confirm that `wev` reports the F13 keysym, not an XF86 substitute.
1. Switch to RU with the existing `Super+S` binding and repeat the test.
1. Confirm the same F13 event with no printable letter before it.

If `wev` does not report F13, debug the XKB option and host layout path before changing the QMK
combo definition.

### B. Negative Sequential Tests

For every enabled combo:

1. Press its keys sequentially with pauses longer than the active combo term.
1. Confirm that the ordinary keys are produced and the F-key action does not fire.
1. Repeat in US and RU.
1. Repeat in both press orders for two-key combos and in several orders for longer combos.

The boundary case is important: after a shorter combo has already fired, adding another key must not
retroactively replace its output. The longer combo wins only when its full key set is accepted
before the shorter combo activates.

### C. Overlap Tests

| Input                     | Required result    |
| ------------------------- | ------------------ |
| `F+J` inside the term     | F13 only           |
| `S+F+J` inside the term   | F14 only           |
| `X+C` inside the term     | F15 only           |
| `X+C+V` inside the term   | F16 only           |
| `M+,+.` inside the term   | F17 only           |
| `X+C+,+.` inside the term | F18 only           |
| `F+J`, then a delayed `S` | No retroactive F14 |
| `X+C`, then a delayed `V` | No retroactive F16 |

Repeat the longer combos with different key orders. Check that no constituent letters leak into the
focused application.

### D. Normal-Typing Tests

Type at normal and maximum comfortable speed in a text editor. Watch for unintended F-key actions.

Include these ASCII regression strings:

```text
fjord
excellent
transform
edge
form, 
love, 
love. 
```

Then repeat in RU using physical-position sequences derived from `lib/ru-keys.nix`. At minimum,
exercise both orders of these pairs inside ordinary text:

```text
F/J
S/F
D/G
X/C
C/V
M/COMM
V/COMM
V/DOT
```

Also run a normal paragraph in each language. Pairwise rarity is a filter, not proof that a fast
roll will never match a combo.

### E. Layer Tests

The initial design targets `_DEF`. By default, QMK checks combo keys against the current layer's
keycodes. Test `_GAM`, `_NAV`, `_SYM`, and `_ALT` for unintended activation.

Do not add `COMBO_ONLY_FROM_LAYER 0` merely to restrict combos to the base layer. That option makes
QMK reference layer 0 keycodes even when another layer is active; it does not mean "only active on
layer 0". If combos must work from the same physical positions on every layer, make that an explicit
decision and test every layer.

### F. Host Action Tests

After the host configuration is active:

1. Run `hyprctl binds` and confirm each expected F-key binding.
1. Trigger each combo once and confirm exactly one host action.
1. Repeat in US and RU.
1. Confirm that normal letter entry does not invoke the action.
1. Reload Hyprland and repeat one positive and one negative test.

### G. Comfort and Task Assignment

- Use two-key combos for frequent, low-risk actions.
- Use three-key combos for less frequent actions.
- Reserve four-key combos for rare or deliberately hard-to-trigger actions.
- Do not assign destructive actions to a combo that has not passed normal-typing tests.
- Test repeated presses on the physical keyboard. Reject or move any chord that causes pain, finger
  crossing, or frequent misses.

## Candidate Pool

This pool is a menu for later iterations, not an instruction to enable everything. It contains 52
entries: 49 baseline candidates and three conditional index-finger rockers. All entries were checked
for duplicate key sets, mixed physical rows, forbidden mod-tap keys, and constituent pair
frequencies. The 49 baseline entries additionally have no same-finger conflicts; the conditional
rockers are listed separately with their RU pair rates.

The frequency check used both press orders and raw adjacent characters, including punctuation. The
sample contained about 774k English and 263k Russian characters from general reference text. The
heuristic ceiling was 2.5 hits per 1000 adjacent non-space pairs for the worst constituent pair.
This is not a research-derived safety threshold and not a model of the user's personal typing.
Longer combos were also checked as full key-set permutations; zero occurrences in the sample does
not prove zero risk.

### Two Keys: Preferred

Home row, one hand:

```text
S+F     D+G     H+K
```

Top or bottom row, one hand:

```text
X+C     X+V     Y+I     M+,     ,+.
```

Two hands:

```text
F+J     S+J     D+;     W+U
X+M     V+,     V+.
```

### Two Keys: Reserve

```text
K+;     U+I     G+L     Q+W     Q+E
Q+P     A+;     C+V     K+L     L+;
```

Reserve entries have a comfort drawback, a less favorable finger transition, or a higher observed
pair rate than the preferred set. In particular, `K+;` combines a pinky with a one-column gap.

### Three Keys: Preferred

Home row:

```text
S+F+J
D+G+;
S+K+;
G+L+;
G+K+L
```

Bottom row:

```text
X+C+V
M+,+.
X+M+,
V+M+,
V+,+.
```

### Three Keys: Reserve

Top row:

```text
Q+W+P
Q+W+U
Q+W+Y
Q+W+R
```

Additional home-row candidates:

```text
A+K+;
H+K+;
K+L+;
```

### Four Keys: Preferred Candidates

Bottom row:

```text
X+C+,+.
C+V+,+.
```

Home row:

```text
G+K+L+;
S+K+L+;
D+G+L+;
```

### Four Keys: Reserve

```text
S+F+J+;
Q+W+U+I
```

`S+F+J+;` has a wide right-hand span. `Q+W+U+I` uses the top row and has the highest observed
constituent-pair rate remaining in the pool.

### Conditional Index-Finger Rockers

These candidates are retained only for an intentional index-finger rocker technique. Every
constituent RU pair must remain below 1.0 hit per 1000 adjacent non-space pairs in the evaluation
sample. All three passed this stricter filter:

| Candidate | Worst RU constituent-pair rate |
| --------- | ------------------------------ |
| `Y+U`     | 0.891 per 1000                 |
| `Y+U+I`   | 0.891 per 1000                 |
| `Q+W+Y+U` | 0.999 per 1000                 |

The threshold is a conservative heuristic, not a research-derived cutoff. Before assigning an
action, verify that the index finger can rock across `Y+U` without pressing adjacent keys, then run
the RU normal-typing and negative sequential tests. Inclusion here is not a claim about comfort.

### Frequency-Based Exclusions

Do not reintroduce these merely because their positions look convenient:

```text
S+D       D+F       J+K       G+H
S+D+F     A+S+D+F   J+K+L+;
Z+X+C     Z+X+C+V   N+M+,+.
```

They contain relatively frequent constituent sequences in at least one evaluated layout. All combos
containing `Z` or `/` are additionally excluded from this procedure because those positions are
mod-taps in the current keymap.

### Same-Finger Exclusions

These index-finger shapes fail the conditional RU pair filter:

| Excluded pair | RU pair rate    |
| ------------- | --------------- |
| `F+G`         | 2.375 per 1000  |
| `R+T`         | 3.637 per 1000  |
| `N+M`         | 4.647 per 1000  |
| `V+B`         | 9.551 per 1000  |
| `H+J`         | 18.561 per 1000 |

They are excluded because of the measured RU pair rate, not because same-finger rocker technique is
universally bad. Other same-finger shapes require the same RU filter and a separate physical test.

## Adding Another Combo

1. Choose a candidate from the pool or document why a new position set is needed.
1. Verify that every key has the expected plain keycode on `_DEF`.
1. Check every constituent pair in both US and RU using `lib/ru-keys.nix`.
1. Enumerate all existing combos that are subsets or supersets of the new combo.
1. Assign an unused F-key output.
1. Add one focused QMK diff.
1. Build and run its positive, negative, overlap, typing, layer, and host-action tests.
1. Only then consider assigning a real action or adding another combo.

## Completion Report

Return a concise report with:

```text
Changed files:
Starter combos implemented:
Firmware build result:
Firmware target and flash status:
xkeyboard-config / kb_options:
Host validation results:
US transport test:
RU transport test:
Sequential negative tests:
Overlap tests:
Normal-typing tests:
Layer tests:
Final COMBO_TERM and timer mode:
Remaining misfires or comfort issues:
```

Do not claim completion if the firmware only compiled or if US/RU behavior was not observed on the
physical keyboard.

## Sources

- [QMK: Combos](https://docs.qmk.fm/features/combo)
- [QMK: Basic Keycodes](https://docs.qmk.fm/keycodes_basic)
- [Hyprland: Lua Binds](https://raw.githubusercontent.com/hyprwm/hyprland-wiki/main/content/configuring/core/binds/_index.md)
- [Hyprland: F13-F24 as Usual Function Keys](https://github.com/hyprwm/hyprland-wiki/blob/5e1782bdd040e20ebe95e125ba72af4c92856345/content/Configuring/Uncommon-tips-%26-tricks.md#set-f13-f24-as-usual-function-keys)
- [Hyprland: Keyboard Layouts](https://raw.githubusercontent.com/hyprwm/hyprland-wiki/main/content/configuring/core/binds/keyboard-layouts.md)
- [Beattie: Investigating the Design and Performance of Letter Chords](https://harvest.usask.ca/items/2beb6b57-0d58-4361-b5e2-cf1859596879)

The Beattie result directly concerns two-letter chords: compact, centrally located, same-row,
one-handed chords performed best in its desktop design study. Applying those criteria to the
three-key and four-key candidates is a design recommendation, not a directly verified experimental
result.
