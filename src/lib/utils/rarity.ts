import type { ItemRarity } from '@/lib/types';

export function rarityClass(rarity?: ItemRarity | string) {
  return `rarity-card rarity-${String(rarity || 'Common').toLowerCase()}`;
}

export const rarityOptions: ItemRarity[] = ['Common', 'Uncommon', 'Rare', 'Epic', 'Legendary', 'Ascendant', 'Mythical'];
export const legacyRarityOptions = rarityOptions.filter((rarity) => rarity !== 'Ascendant');

export function normalizeItemRarity(value: unknown): ItemRarity {
  return rarityOptions.includes(value as ItemRarity) ? value as ItemRarity : 'Common';
}

export function hasLegendaryWeaponEligibility(type: string, rarity: ItemRarity) {
  return type === 'weapon' && (rarity === 'Legendary' || rarity === 'Ascendant');
}
