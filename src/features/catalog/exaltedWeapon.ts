// Older database records and workbook rows still use the original classification.
export function exaltedWeaponText(text: string) {
  return text.replace(/\blegendary\s+weapons?\b/gi, match =>
    /weapons$/i.test(match) ? 'Exalted Weapons' : 'Exalted Weapon');
}

export function itemDisplayName(item: { name: string; displayName?: string | null }) {
  const name = item.displayName || item.name;
  return /^legendary\s+weapons?$/i.test(name.trim()) ? exaltedWeaponText(name) : name;
}

export function readExaltedWeapon(value: Record<string, unknown>, metadata?: Record<string, unknown>) {
  const enabled = value.exaltedWeapon ?? value.legendaryWeapon ?? metadata?.legendaryWeapon;
  return typeof enabled === 'boolean' ? enabled : undefined;
}
