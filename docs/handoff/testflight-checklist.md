# TestFlight Checklist — 4-Week Free Trial

## Before upload
- [ ] `./scripts/wt-build.sh` passes.
- [ ] `./scripts/wt-test.sh` passes.
- [ ] `Paths.json` decodes (`BundledPathContentTests`).
- [ ] Info.plist has `ITSAppUsesNonExemptEncryption = false`.
- [ ] Version and build number bumped in Xcode.

## Upload
- [ ] Archive with the `Tomeet` scheme, generic iOS device destination.
- [ ] Upload to App Store Connect.
- [ ] Add the 10–20 trial testers to an internal or external TestFlight group.
- [ ] Fill in Test Information: what the trial is, how to give feedback.

## Trial operation
- [ ] Tell testers the trial is free and every path is unlocked.
- [ ] Ask testers to join the Finance path on day one so the weekly unlock starts.
- [ ] Feedback channel: the agreed WeChat group; ask for one note per week.
- [ ] At the end of week 4, ask only: “Would you continue if this became paid?”
- [ ] Do not add IAP during the trial.

## Known limits
- No accounts: reinstalling loses notes and enrollment.
- WeChat Reading has no public API; notes are pasted manually.
- Only the Finance path is signed off; other directions are placeholders in the catalog structure.
- Enrollments pin `pathVersion`, but screens currently render the bundled catalog version. Before publishing a new path version, either bundle prior definitions and resolve by `enrolled.pathVersion`, or show an explicit “this path has a new version” state — otherwise in-progress users see swapped content and stale `completedBookKeys`.
- Imported WeChat notes for a book the user has not added to the library can't be linked to a path book; they appear under All notes only.
