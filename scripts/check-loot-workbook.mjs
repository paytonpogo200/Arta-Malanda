import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {loadSource} from './test-support/load-project-source.mjs';

const project = new URL('../', import.meta.url);

const input = process.argv[2];
assert.ok(input, 'Pass the workbook path, or --base64-stdin for a shared read.');
const raw = input === '--base64-stdin' ? Buffer.from(readFileSync(0, 'utf8'), 'base64') : readFileSync(input);
const { parseLootWorkbook } = loadSource(new URL('src/features/exploration/workbook.ts', project));
const { getWeightedLootItems, getLootRollCount } = loadSource(new URL('src/features/exploration/data.ts', project));
const workbook = parseLootWorkbook(raw);
const script = readFileSync(new URL('supabase/RUN_THIS_IN_SUPABASE_PART_2.sql', project), 'utf8');
const rows = JSON.parse(script.match(/\$loot\$(\[.*?\])\$loot\$/s)[1]);
const seedSettings = JSON.parse(script.match(/\$settings\$(\{.*?\})\$settings\$/s)[1]);

const sorted = (items) => [...items].sort((a, b) => a.name.localeCompare(b.name));
// The seed also stores a derived material column; compare the workbook fields themselves.
const comparableRows = rows.map(({ material, ...row }) => {
  const inferred = row.convertScaleItem.replace(/ Scale$/i, '');
  if (row.convertible) assert.equal(material, inferred, `${row.name}: forge material`);
  return row;
});
assert.deepEqual(sorted(comparableRows), sorted(workbook.rows));
// Formula source strings are metadata; parity uses the parser's effective settings.
const effective = (settings) => Object.fromEntries(Object.entries(settings).filter(([key]) => key !== 'sourceFormulas'));
assert.deepEqual(effective(seedSettings), effective(workbook.settings));
assert.equal(rows.find(({ name }) => name === 'Dragonscale Bow').convertScaleNumber, 1);
assert.ok(rows.every(({ rarity }) => rarity !== 'Ascendant'));
const sourceRows = workbook.rows.map((row) => ({ ...row, id: row.name }));
const seedRows = comparableRows.map((row) => ({ ...row, id: row.name }));
const { biomes, difficulties, poolSizes, roomTypes, luckPotionOptions } = workbook.settings;
let combinations = 0;
for (const biome of biomes) for (const difficulty of difficulties) for (const poolSize of poolSizes) {
  for (const roomType of roomTypes) for (const luck of luckPotionOptions) {
    const actual = getWeightedLootItems(seedRows, seedSettings, biome, difficulty, poolSize, roomType, luck);
    const expected = getWeightedLootItems(sourceRows, workbook.settings, biome, difficulty, poolSize, roomType, luck);
    assert.deepEqual(actual, expected, JSON.stringify([biome, difficulty, poolSize, roomType, luck]));
    assert.ok(actual.every(({ item }) => item.weight > 0), 'Zero-weight loot appeared in a pool.');
    assert.equal(getLootRollCount(seedSettings, poolSize, roomType), getLootRollCount(workbook.settings, poolSize, roomType));
    combinations += 1;
  }
}
console.log(`${rows.length} item rows and ${combinations.toLocaleString('en-US')} generator settings combinations match. Dragonscale Bow: 1 scale.`);
