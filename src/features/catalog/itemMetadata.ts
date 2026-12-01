import { ATTRIBUTE_KEYS, type ItemAbility, type ItemGrantDefaults } from '@/lib/types';

export function normalizeAbilities(raw: unknown): ItemAbility[] {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap((candidate: unknown) => {
    if (!candidate || typeof candidate !== 'object') return [];
    const row = candidate as Record<string, unknown>;
    if ((row.kind !== 'active' && row.kind !== 'passive') || typeof row.name !== 'string' || typeof row.description !== 'string') return [];
    return [{
      kind: row.kind, name: row.name, description: row.description,
      ...(typeof row.cost === 'string' ? { cost: row.cost } : {}),
      ...(typeof row.charges === 'number' ? { charges: row.charges } : {}),
      ...(typeof row.cooldown === 'string' ? { cooldown: row.cooldown } : {}),
      ...(typeof row.conditions === 'string' ? { conditions: row.conditions } : {})
    }];
  });
}

export function normalizeGrantDefaults(raw: unknown): ItemGrantDefaults | undefined {
  if (!raw || typeof raw !== 'object') return undefined;
  const row = raw as Record<string, unknown>;
  return {
    spellId: typeof row.spellId === 'string' ? row.spellId : undefined,
    enhancements: Array.isArray(row.enhancements) ? row.enhancements.filter(key => ATTRIBUTE_KEYS.includes(key)) : undefined,
    potionProperty: typeof row.potionProperty === 'string' ? row.potionProperty : undefined,
    potionStrength: typeof row.potionStrength === 'string' ? row.potionStrength : undefined,
    potionQuality: typeof row.potionQuality === 'string' ? row.potionQuality : undefined
  };
}
