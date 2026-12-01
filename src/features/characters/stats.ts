import type { Character, AttributeKey } from '@/lib/types';

export function armorDefenseBase(armor?: string) {
  const normalized = (armor ?? '').toLowerCase();
  if (normalized.includes('heavy')) return 13;
  if (normalized.includes('medium')) return 10;
  if (normalized.includes('light')) return 7;
  return 0;
}

export function activeAttributeValue(character: Character, key: AttributeKey) {
  return character.effectiveStats?.[key] ?? character.attributes[key] ?? 0;
}

export function characterSheetStats(character: Character) {
  return {
    defense: character.effectiveStats?.defense ?? character.attributes.vitality,
    magicResist: character.effectiveStats?.magic_resist ?? character.magicResist,
    maxHp: character.effectiveStats?.health ?? character.maxHp,
    maxMana: character.effectiveStats?.mana ?? character.maxMana
  };
}
