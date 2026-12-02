# Phases 4 and 5: Guided Item Creation

## DM workflow

Open **Update Assets > Item Catalog > Create item**, or inspect a definition to edit or duplicate it. A DM can also use **Create item** on an empty character inventory slot, or open an empty house or stable slot. Independent, non-book items can be edited through inventory or property inspection. Existing authored books still use their revision-aware book edit flow; a new one-off book can be written in the wizard's Appearance stage. Publishing a book in a library and entering a custom shop service remain dedicated shop workflows.

| Stage | What appears |
| --- | --- |
| Basics | Name, type, rarity, and permanent or one-off where both are possible. No modifier toggle or loot settings. |
| Properties | Description and relevant options: material and category, stackability, half-unit quantities for materials and ores, handedness, storage capacity, existing potion effects, and supported forge eligibility. Other details such as damage dice, uses, and lore can be recorded as descriptive property lines. |
| Effects & Abilities | Optional signed flat or percentage effects, with a campaign class or everyone; optional descriptive abilities. Mundane items can skip this stage or open it to add abilities. |
| Appearance | Existing item icons and rarity styles. The real inventory tile updates while editing; the actual shared inspection is beside the form on desktop and below it on mobile. |
| Review | Destination and quantity, optional **Test on Character**, and explicit confirmation. Back navigation retains entries; crossing an incompatible type change or discarding a draft requires confirmation. |

A permanent definition can be saved without a grant. Direct assignment grants a linked copy, and both operations succeed or roll back together. Editing keeps the definition ID, with linked copies reading the new shared definition. Duplication creates a new ID and cannot move or copy ownership. A one-off needs a character or an existing property slot; it is not inserted into the catalog. Animals and storage keep their existing placement rules.

## Effects and Data

- Numerical effects use the Phase 3 array of signed stat adjustments and canonical class keys. Persistent flat modifiers, structured effects, and per-instance enhancement deltas are combined by the existing equipment engine. Inactive class effects remain listed.
- Descriptive abilities store a name, description, and optional use details in the existing definition or instance modifier document. They persist through transfers but never execute combat mechanics automatically.
- Exalted Weapon controls are optional for eligible Legendary and Ascendant weapons and off for new designs. Legacy eligible designs retain their prior treatment. Flat Exalted Weapon bonuses use the same engine; Ascendant retains its deep-crimson rarity.
- Catalog forge defaults give a newly granted or newly bought catalog copy its starting enchantment or up to three enhancements. Actual enhancement counts, bonuses, and spell names are stored on the copy. Editing the definition does not erase previous forge work. Shop items resold from an existing inventory keep their individual metadata.
- The existing catalog, inventory, characters, spell catalog, and book tables remain the only stores. Existing JSON fields carry abilities, Exalted Weapon opt-in, grant defaults, and independent display properties. The stored `legendaryWeapon` key and original workbook item names are preserved for compatibility. No data migration is required for the rename.

## Read-Only Character Testing

`preview_item_equipment` is a DM-authorized, read-only function. It removes the item occupying the chosen slot from a hypothetical loadout, adds the draft, and uses `compute_equipment_stats`, also used by live equipment. The shared calculator preserves original-base percentages and one final round. The test displays the replaced item, current/projected/delta stats and class conditions. A shield conflict is reported rather than simulated. Current HP and Mana may be capped downward but are not restored by a higher maximum.

The database test compares snapshots of character, inventory, catalog, shop, and wallet records before and after simulation, then checks the projected stats against actually equipping the same item. It also checks direct RPC authorization, assignment rollback, one-off quantities, gifting, completed trades, shop purchases, and grant-default preservation.

## Local Verification

- SQL validation passed (346 functions, 118 app RPC calls), along with TypeScript including unused-code checking, ESLint, and a local production build.
- 36 local tests passed for the creator, equipment, catalog, books, and scheduling. The creator test installs both SQL parts and reruns them with saved items and definitions present.
- The browser test against a disposable local database passed for guided creation, editing, duplication, archiving, live preview and testing, linked and one-off grants, desktop/mobile bounds, and unsaved changes. All 14 book browser checks also passed after the shared modal layout change.
- Read-only workbook comparison: 165 item rows and 3,360 generator combinations match. No workbook, drops, weights, or probability changes.

## Release Gate

No changes have been pushed, deployed, or applied to production. Before a release, restore a recent isolated copy of the production database, take a before snapshot, run SQL Part 1 and then Part 2, and run both again. Compare existing item IDs and links, quantities, grant and forge state, ownership, placement, book data, and loot rows. Retest DM and player permissions and ordinary gameplay on that copy before authorizing deployment. The local database tests do not replace this rehearsal.

Phase 6 has not started. Stable catalog IDs, explicit quantity and stack rules, and the separation between shared definitions and owned instances are available for future workbook work; any workbook schema must account for the structured modifiers and descriptive abilities without changing loot eligibility by default.
