# Design Review — 2026-12-19

Platform: iOS 26, SwiftUI, iPhone-first.
Artifact reviewed: SwiftUI source (existing screens + the six new features as built in this
branch) and the reference PNGs under `refer/ios_apps/books/`.
References loaded: `accessibility.md`, `layout.md`, `typography.md`, `color.md`,
`designing-for-ios.md`, `tab-bars.md`, `sheets.md`, `rating-indicators.md`, `feedback.md`,
`motion.md`, `playing-haptics.md`, `privacy.md`, `generative-ai.md`, `writing.md`
(plus `dark-mode.md` best-practice scan).

Citation format: `file › heading`. All pages are the copies in
`~/.claude/skills/apple-design/references/hig/`.

## Thesis

Tomeet is a quiet reading app: one book in front of you, no feed, no counters shouting. The six
new features must earn their place inside that thesis — a journal and a growth shelf are allowed
to be *personal*, not *gamified*. The design decision that follows from it: growth is rendered as
**a bookshelf you have grown**, not as badges or points.

## Findings

### 1. No top-level navigation for the four new destinations — High — **applied**

`RootView` is a single Home screen with the Library in a sheet; the previous commit deliberately
removed the tab bar. Four new peer destinations (Home, Discover, Growth, Journal) with no shared
container would force one of them into a toolbar or a menu, which hides it.

`tab-bars.md › Best practices`: use a tab bar for peer top-level destinations; tabs navigate, they
don't act; keep labels to one word. A tab bar also gives each destination a stable,
one-handed-reachable entry point.

Applied: `RootView` now hosts a four-tab `TabView` (Home / Discover / Growth / Journal). Library
stays a sheet opened from Home, because it is a *collection of the current book context*, not a
peer destination. Trade-off recorded in the architecture doc and in open questions: this reverses
the 2026-12-08 "no tab bar" decision; reverting is a one-file change.

### 2. Light-mode lock leaves no dark answer — High — **not applied (documented)**

`RootView` applies `.preferredColorScheme(.light)` and `Theme` defines a single light palette.

`color.md › Best practices`: all colors must work in light, dark, and increased-contrast contexts;
supply both variants even if the app ships in one appearance. `dark-mode.md › Best practices`:
respect the system appearance rather than forcing one.

Not applied: recoloring the whole existing app is a design decision that needs a visual direction,
not a refactor side effect. The new screens use only `Theme` tokens, so when a dark palette is
added it lands in one file. The reader keeps its paper metaphor deliberately (the seven reading
themes are already content-level color, not system appearance). Recorded as an open question.

### 3. Animal unlock communicated by color alone — High — **applied**

The growth mechanic (an animal appears when you have read enough) naturally reads as "the card goes
from grey to colored", which fails for color-blind users and for VoiceOver.

`accessibility.md › Best practices`: convey information with more than color alone — add distinct
shapes, icons, or labels.

Applied: every animal card carries the animal name, a numeric requirement line ("120 min to
unlock"), a lock glyph when locked, and an `accessibilityLabel` that states locked/unlocked plus
progress. The unlocked state also changes the symbol rendering mode (filled vs outline), so the
state survives greyscale.

### 4. Ruler spines are thin targets — High — **applied**

A horizontal row of book spines invites tapping a 12–20 pt wide sliver.

`accessibility.md › Best practices`: iOS controls default to 44×44 pt; spacing between controls
matters as much as size.

Applied: each spine gets a 44 pt minimum hit height and 44 pt minimum width (the drawn spine can
stay thin inside the target), `contentShape(Rectangle())`, and an `accessibilityElement` with
label "《title》, N minutes" and value for its height. The ruler also has a text list fallback
below the graphic, so the information is never only spatial.

### 5. Rating control default is too small and unlabeled — High — **applied**

`rating-indicators.md › Best practices`: make the rating control easy to hit and state the current
value; don't rely on the star glyph alone.

Applied: the journal's reflection sheet uses five 44×44 pt buttons, filled vs outlined stars
(shape, not only color), an explicit "N of 5" text label, and `accessibilityValue`. Tapping the
same star again clears the rating, so the control is reversible.

### 6. API key entry and storage — High — **applied**

`privacy.md › Best practices`: request only the data you need; be transparent about collection and
use. `generative-ai.md › Best practices`: communicate where the app uses AI, and disclose how
personal information is used and stored.

Applied: the provider settings screen states, in place, that the key is stored in the iOS Keychain
on this device only and is sent only to the endpoint the user typed. The key field is
`SecureField`, never logged, never written to SwiftData/UserDefaults; the model stores only a
Keychain account id. The built-in DeepSeek path remains the default; the app's own server key is
never exposed.

### 7. AI output presented as fact / silent failure — High — **applied**

`generative-ai.md › Best practices`: raise awareness of hallucinations and set expectations about
what the feature can and cannot do; keep people in control with retry.

Applied: the chat footer reads "AI can be wrong. Check important details against the book."
Errors are shown as an inline, retryable message in the transcript; a failed request never leaves
a fake assistant bubble. The user can stop a stream and send again. Each request carries the
current chapter's excerpt as context; this build does not surface a chapter citation in the
answer (recorded as a limit in the summary).

### 8. Unlock animation vs delight-as-decoration — Medium — **applied (bounded)**

`motion.md › Best practices`: add motion purposefully; don't add motion for its own sake; make it
optional and pair it with haptics.

Applied: one short scale/fade when a newly unlocked animal first appears, gated on
`accessibilityReduceMotion` (cross-fade instead), plus a single `.success` haptic. No looping
animation, no confetti, no animation on the frequently-visited growth list itself.

### 9. Empty / loading / error copy — Medium — **applied**

`feedback.md › Best practices`: give specific, actionable feedback near the action.
`writing.md › Best practices`: sentence case, plain language, say what happened and what to do.

Applied: journal empty state explains how a record is created ("Write down what a book left with
you — a line is enough"); discover empty state offers "Clear filters"; AI failure says "I
couldn't reach the AI service. Check your connection and send again." instead of a blank
transcript.

### 10. Recommendation reasons must be true — Medium — **applied**

`writing.md › Best practices`: don't overpromise; copy should describe what the system actually
did.

Applied: each recommendation reason is generated from the fields that matched ("Because you read
*Know Yourself*" / "Same theme: love and relationships" / "Short read: under 4 hours"). When no
field matches, the card says "From the public-domain shelf" rather than inventing a rationale.

### 11. Library sheet remains the only modal collection — Low — **applied (unchanged)**

`sheets.md › Best practices`: one sheet at a time, a grabber when resizable, a way out besides
Done.

Applied: no change needed; the new features use the same sheet conventions (detents where useful,
close button, swipe to dismiss). The reflection composer uses a medium detent and a grabber.

## Counts

| Severity | Count | Applied | Not applied |
| --- | --- | --- | --- |
| Critical | 0 | 0 | 0 |
| High | 7 | 6 | 1 (#2 dark mode) |
| Medium | 4 | 4 | 0 |
| Low | 1 | 1 | 0 |

## Judgment calls (not HIG-backed)

- The growth shelf shows animals only once the user has any reading record; a brand-new user sees
  a single sprout and a sentence, not an empty grid of locked cards. This is product judgment, not
  a guideline.
- Journal statistics are deliberately text-first. A chart would be prettier; the brief's journal
  asks for "stats, ratings, reflections", and text survives Dynamic Type and VoiceOver better.
- The ruler's proportional heights use **reading time**, not book length. A long book you abandoned
  should not look like an achievement.