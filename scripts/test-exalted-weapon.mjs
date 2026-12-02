import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadSource } from './test-support/load-project-source.mjs';

const { exaltedWeaponText, itemDisplayName } = loadSource('src/features/catalog/exaltedWeapon.ts');
const { normalizeItemCatalogEntry } = loadSource('src/features/assets/data.ts');
const { normalizeInventoryItem } = loadSource('src/features/inventory/data.ts');
const { matchesCatalogNameSearch } = loadSource('src/features/catalog/search.ts');
const { hasExaltedWeaponEligibility } = loadSource('src/lib/utils/rarity.ts');
const { itemDesignPayload, startItemDesign } = loadSource('src/features/catalog/itemDesign.ts');

test('Exalted presentation preserves stored identifiers and both eligible rarities', () => {
  const legacy = { id:'weapon', key:'legendary-weapon', name:'Legendary Weapon', type:'weapon', rarity:'Legendary',
    defaultModifiers:{ accuracy:3, legendaryWeapon:true }, abilities:[{name:'Guard',description:'An old ability',kind:'passive'}] };
  const item = normalizeItemCatalogEntry(legacy);
  assert.equal(item.name, legacy.name);
  assert.equal(item.rarity, 'Legendary');
  assert.equal(itemDisplayName(item), 'Exalted Weapon');
  assert.equal(itemDisplayName({name:'Legendary Armor'}), 'Legendary Armor');
  assert.equal(exaltedWeaponText('legendary weapons require Legendary rarity'), 'Exalted Weapons require Legendary rarity');
  assert(matchesCatalogNameSearch(item,'exalted weapon'));
  assert(matchesCatalogNameSearch(item,'legendary weapon'));
  assert.equal(item.exaltedWeapon,true);
  assert.equal(normalizeInventoryItem({ ...legacy, legendaryWeapon:true }).exaltedWeapon,true);
  assert.equal(normalizeInventoryItem({ ...legacy, exaltedWeapon:false, legendaryWeapon:true }).exaltedWeapon,false);
  for (const rarity of ['Legendary','Ascendant']) assert(hasExaltedWeaponEligibility('weapon',rarity));
  assert(!hasExaltedWeaponEligibility('armor','Legendary'));
  assert(!hasExaltedWeaponEligibility('weapon','Common'));
  const saved = itemDesignPayload(startItemDesign('edit',item));
  assert.equal(saved.defaultModifiers.legendaryWeapon,true);
  assert.equal(saved.defaultModifiers.accuracy,3);
  assert.equal(saved.name,legacy.name);
});
