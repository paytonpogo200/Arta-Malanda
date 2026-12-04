# Quality-of-life release

## Supabase and Vercel

1. Verify the production backup and finish any active combat before applying the release.
2. In the production Supabase SQL Editor, run [Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql), then [Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql). Stop on an error. The SQL Editor tabs aren't needed after both run successfully.
3. Merge the matching GitHub branch to the production branch after both SQL parts complete. Check the Vercel build, then verify the new controls using test characters first.

Part 1 adds the private portrait table, encounter turn columns, and support for versioned book spacing values. Part 2 installs the authenticated portrait, party travel, and turn-advance endpoints. No existing portraits, books, initiative values, or character locations are overwritten by the new schema.

## Behavior

- Book spacing: **1.00, 1.18, 1.36, 1.54, 1.72**. Older numeric preset IDs render at their previous ratios; new choices store the ratio. Existing text is not rewritten.
- Portraits: JPEG, PNG, or WebP originals up to 30 MB. The browser resizes large photos before upload; the server still validates and saves a 384 × 384 WebP. Image bytes stay out of roster responses. Supabase stores one row per character; replacement is atomic, removal restores the default avatar, and deleting a character removes its portrait.
- Party Travel includes player-owned campaign characters by default, excluding unassigned characters and DM testers. The database checks every traveler and resolves the destination using the same rules as the character sheet.
- **Next Turn** changes the active combatant and advances the round, without editing initiative. Duplicate tokens for one character share a turn; zero-HP participants remain visible but are skipped. **Start Turn** still applies effects separately, so Next Turn never applies damage or regeneration on its own.
- **Mass Adjustments** previews HP and mana changes for selected encounter participants, including enemies. **Reset Health & Mana** restores everyone present, including defeated participants and enemies, without clearing effects. The active token has a distinct outline. **Undo** restores the last tracked action in the current turn and refuses to overwrite a combatant or character changed since that action.
- Item Creator no longer displays Material or Category; existing values, catalog imports, and equipment logic are unchanged.
