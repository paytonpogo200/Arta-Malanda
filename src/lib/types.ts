export type UserRole = 'player' | 'dm';
export type CharacterKind = 'player' | 'enemy' | 'npc' | 'tamed_beast';
export type BattleStatus = 'active' | 'ended';
export type ItemRarity = 'Common' | 'Uncommon' | 'Rare' | 'Epic' | 'Legendary' | 'Ascendant' | 'Mythical';
export type ItemType =
  | 'weapon'
  | 'armor'
  | 'shield'
  | 'pet'
  | 'accessory'
  | 'storage'
  | 'material'
  | 'catalyst'
  | 'rune'
  | 'ore'
  | 'potion'
  | 'food'
  | 'plant'
  | 'fabric'
  | 'tool'
  | 'book'
  | 'quest'
  | 'spell book'
  | 'currency'
  | 'misc';

export const ATTRIBUTE_KEYS = [
  'strength',
  'accuracy',
  'intelligence',
  'vitality',
  'recovery',
  'mana_regen',
  'charisma',
  'wisdom_cunning',
  'perception',
  'alchemy',
  'stealth',
  'agility'
] as const;

export type AttributeKey = (typeof ATTRIBUTE_KEYS)[number];
export type CharacterAttributes = Record<AttributeKey, number>;

export const DEFAULT_ATTRIBUTES: CharacterAttributes = {
  strength: 0,
  accuracy: 0,
  intelligence: 0,
  vitality: 0,
  recovery: 0,
  mana_regen: 0,
  charisma: 0,
  wisdom_cunning: 0,
  perception: 0,
  alchemy: 0,
  stealth: 0,
  agility: 0
};

export const ATTRIBUTE_LABELS: Record<AttributeKey, string> = {
  strength: 'Strength',
  accuracy: 'Accuracy',
  intelligence: 'Intelligence',
  vitality: 'Vitality',
  recovery: 'Recovery',
  mana_regen: 'Mana Regen',
  charisma: 'Charisma',
  wisdom_cunning: 'Wisdom/Cunning',
  perception: 'Perception',
  alchemy: 'Alchemy',
  stealth: 'Stealth',
  agility: 'Agility'
};

export type LoadoutModifierKey =
  | AttributeKey
  | 'armor'
  | 'shield'
  | 'defense'
  | 'defence'
  | 'magic_resist'
  | 'magicResist'
  | 'magicResistance'
  | 'health'
  | 'hp'
  | 'maxHp'
  | 'max_hp'
  | 'mana'
  | 'maxMana'
  | 'max_mana';
export type LoadoutModifiers = Partial<Record<LoadoutModifierKey, number>>;
export type EquipmentStat = AttributeKey | 'defense' | 'magic_resist' | 'health' | 'mana';
export type EquipmentEffect = { stat: EquipmentStat | 'other'; customLabel?: string; mode: 'flat' | 'percent'; value: number; classKey?: string };
export type EffectiveStats = Record<EquipmentStat, number>;
export type ItemAbility = {
  kind: 'active' | 'passive'; name: string; description: string;
  cost?: string; charges?: number; cooldown?: string; conditions?: string;
};
export type ItemGrantDefaults = {
  spellId?: string; enhancements?: AttributeKey[];
  potionProperty?: string; potionStrength?: string; potionQuality?: string;
};

export type ItemCatalogEntry = {
  revision?: number;
  visualIcon?: ItemType;
  id: string;
  key: string;
  name: string;
  type: ItemType;
  rarity: ItemRarity;
  category: string;
  properties: string[];
  quantityStep: number;
  stackable: boolean;
  defaultModifiers: LoadoutModifiers;
  effects?: EquipmentEffect[];
  abilities?: ItemAbility[];
  exaltedWeapon?: boolean;
  grantDefaults?: ItemGrantDefaults;
  material: string;
  isTwoHanded: boolean;
  storageCapacity: number;
  notes: string;
  canBeEnhanced: boolean;
  canBeEnchanted: boolean;
  active: boolean;
  order: number;
};

export type Profile = {
  id: string;
  displayName: string;
  role: UserRole;
};

export type ClassTemplate = {
  id: string;
  key: string;
  name: string;
  role: string;
  armor: string;
  identity: string;
  inventorySlots: number;
  spellSlots: number;
  baseHp: number;
  baseMana: number;
  baseMagicResist: number;
  attributes: CharacterAttributes;
  passives: string[];
  tokenColor: string;
};

export type Character = {
  id: string;
  name: string;
  kind: CharacterKind;
  ownerUserId: string | null;
  classKey: string;
  className: string;
  level: number;
  maxHp: number;
  currentHp: number;
  maxMana: number;
  currentMana: number;
  magicResist: number;
  inventorySlots: number;
  inventoryOpenSlots?: number;
  giftInventoryOpen: boolean;
  spellSlots: number;
  attributes: CharacterAttributes;
  effectiveStats?: EffectiveStats;
  classPassives: string[];
  personalPassives: string;
  tokenColor: string;
  locationCityKey: string | null;
  portraitRevision?: string;
  locationName: string;
  previousOwnerName?: string;
};

export type LoadoutSlot =
  | 'weapon'
  | 'armor'
  | 'shield'
  | 'active-pet'
  | 'accessory-1'
  | 'accessory-2'
  | 'accessory-3'
  | 'accessory-4';

export type InventoryItem = {
  effects?: EquipmentEffect[];
  abilities?: ItemAbility[];
  exaltedWeapon?: boolean;
  category?: string;
  catalogItemId?: string;
  independent?: boolean;
  visualIcon?: ItemType;
  properties?: string[];
  quantityStep?: number;
  bookData?: import('@/features/books/content').BookData | null;
  bookRevision?: number;
  id: string;
  characterId: string;
  propertyId: string | null;
  parentItemId: string | null;
  name: string;
  displayName?: string;
  itemDescription?: string;
  type: ItemType;
  rarity: ItemRarity;
  quantity: number;
  slotIndex: number;
  loadoutSlot: LoadoutSlot | null;
  stackable: boolean;
  isAccessory: boolean;
  isStorage: boolean;
  storageActive: boolean;
  storageRecovery: boolean;
  storageCapacity: number;
  modifiers: LoadoutModifiers;
  enchantment?: string;
  runeName?: string;
  material?: string;
  enhancementCount: number;
  isTwoHanded: boolean;
  potionStrength?: string;
  potionProperty?: string;
  potionQuality?: string;
  spellBookForm?: 1 | 2;
  canBeEnhanced: boolean;
  canBeEnchanted: boolean;
};

export type CurrencyUnit = {
  id: string;
  systemKey: string;
  key: string;
  name: string;
  symbol: string;
  order: number;
};

export type WalletBalance = {
  unit: CurrencyUnit;
  amount: number;
};

export type House = {
  id: string;
  ownerUserId: string;
  source: 'static' | 'mobile';
  name: string;
  stableName: string;
  cityName: string;
  inventorySlots: number;
  stableSlots: number;
  locked: boolean;
  isMain: boolean;
  displayOrder: number;
  accessible: boolean;
  accessReason: string;
  kind: 'house' | 'stable' | 'wagon-home' | 'caged-wagon';
  storageItemId?: string | null;
  storageCharacterId?: string | null;
  stableStorageItemId?: string | null;
  stableStorageCharacterId?: string | null;
};

export type HouseAccess = {
  owner: boolean;
  dm: boolean;
  house: boolean;
  stable: boolean;
};

export type BattleTerrain = {
  id: string;
  battleId: string;
  x: number;
  y: number;
  type: 'blocked';
};

export type BattleTilePaint = {
  battleId: string;
  x: number;
  y: number;
  color: string;
};

export type City = {
  id: string;
  key: string;
  name: string;
  description: string;
  primaryColor: string;
  secondaryColor: string;
  accentColor: string;
  locked: boolean;
  visibleToPlayers: boolean;
  currentResidence: boolean;
  showUnderConstruction: boolean;
  order: number;
};

export type CityConstructionRequirement = {
  id: string;
  projectId: string;
  item: ItemCatalogEntry;
  requiredQuantity: number;
  contributedQuantity: number;
  complete: boolean;
  order: number;
};

export type CityConstructionProject = {
  id: string;
  cityKey: string;
  name: string;
  status: 'active' | 'ended';
  order: number;
  complete: boolean;
  progress: number;
  requirements: CityConstructionRequirement[];
};

export type MarketProduct = {
  abilities?: ItemAbility[];
  effects?: EquipmentEffect[];
  modifiers?: LoadoutModifiers;
  bookCoverColor?: string;
  bookData?: import('@/features/books/content').BookData | null;
  bookRevision?: number;
  id: string;
  vendorId: string;
  key: string;
  name: string;
  displayName: string;
  description: string;
  type: ItemType;
  rarity: ItemRarity;
  priceCoin: number;
  currencySystemKey: string;
  stockQuantity: number | null;
  available: boolean;
  catalogItemKey: string;
  section: string;
  quantityStep: number;
  kind: 'item' | 'spell' | 'document' | 'service';
  manaCost: number;
  manaLabel: string;
  documentAuthor: string;
  documentContent: string;
  documentPages: string[];
  documentVisibility: 'government' | 'for_sale';
  documentEditorUserId: string | null;
  boardedOwnerUserId: string | null;
  boardedSourceCharacterId: string | null;
  boardedAt: string;
};

export type ShopSection = {
  id: string;
  vendorId: string;
  key: string;
  name: string;
  npcName: string;
  roleLabel: string;
  sectionType: 'standard' | 'sale' | 'rent' | 'holding';
  slotCount: number;
  hidden: boolean;
  order: number;
  productCount: number;
};

export type ShopVendor = {
  id: string;
  cityKey: string;
  key: string;
  name: string;
  npcName: string;
  facility: string;
  category: string;
  blueprintType: 'market' | 'blacksmith' | 'armory' | 'brewery' | 'spell_registrar' | 'library' | 'stable' | 'trading_post';
  payoutCharacterId: string | null;
  boardingFeeCoin: number;
  custom: boolean;
  hidden: boolean;
  order: number;
  sections: ShopSection[];
  products: MarketProduct[];
};

export type SpellSchool = 'arcane' | 'restoration' | 'nature' | 'alchemy' | 'rune' | 'shadow' | 'martial';
export type SpellType = 'Ember' | 'Frost' | 'Water' | 'Poison' | 'Lightning' | 'Earth' | 'Wind' | 'Energy' | 'Defensive Support' | 'Offensive Support' | 'Enhancement' | 'Utility';

export type Spell = {
  id: string;
  key: string;
  name: string;
  school: SpellSchool;
  type: SpellType;
  manaCost: number;
  manaLabel: string;
  summary: string;
  details: string;
  rarity: ItemRarity;
};

export type CharacterSpell = {
  id: string;
  characterId: string;
  spellId: string;
  active: boolean;
  slotIndex: number | null;
  spell: Spell;
};

export type LootPool = {
  id: string;
  key: string;
  name: string;
  description: string;
  order: number;
};

export type LootItem = {
  rollQuantityStep?: number;
  id: string;
  poolId: string;
  name: string;
  category: string;
  biomes: string[];
  minDifficulty: number;
  maxDifficulty: number;
  type: ItemType;
  rarity: ItemRarity;
  minQuantity: number;
  maxQuantity: number;
  weight: number;
  towerBaseOnly: boolean;
  stackable: boolean;
  canBeEnhanced: boolean;
  canBeEnchanted: boolean;
  notes: string;
};

export type LootGeneratorSettings = {
  biomes: string[];
  difficulties: number[];
  poolSizes: string[];
  roomTypes: string[];
  luckPotionOptions: string[];
  baseRollsByPoolSize: Record<string, number>;
  poolMultipliers: Record<string, number>;
  roomMultipliers: Record<string, number>;
  luckPotionMultipliers: Record<string, { legendary: number; mythical: number }>;
  rareBoostRarities: ItemRarity[];
  sourceFormulas: Record<string, string>;
};

export type LootDrop = {
  rollQuantityStep?: number;
  id: string;
  rollNumber: number;
  itemId: string;
  name: string;
  type: ItemType;
  rarity: ItemRarity;
  quantity: number;
  remaining: number;
};

export type BestiaryCategory = string;

export type BestiaryCategoryRecord = {
  key: string;
  name: string;
  hidden: boolean;
  order: number;
};

export type BestiaryEntity = {
  id: string;
  key: string;
  name: string;
  category: BestiaryCategory;
  habitat: string;
  temperament: string;
  wildScore: number;
  hp: number;
  mana: number;
  summary: string;
  details: string;
  stats: Record<string, string>;
  tokenColor: string;
  tokenColorSecondary: string | null;
  unlocked: boolean;
  order: number;
};

export type PersonalScroll = {
  profileId: string;
  contentHtml: string;
  drawingDataUrl: string;
  updatedAt: string | null;
};

export type TradeStatus = 'pending' | 'accepted' | 'declined' | 'cancelled';

export type TradeItem = {
  itemId: string;
  name: string;
  quantity: number;
  type?: ItemType;
  rarity?: ItemRarity;
};

export type TradeOffer = {
  id: string;
  senderUserId: string;
  recipientUserId: string;
  senderCharacterId: string;
  targetCharacterId: string;
  senderCharacterName: string;
  targetCharacterName: string;
  status: TradeStatus;
  offerNote: string;
  requestNote: string;
  offeredItemId: string | null;
  offeredItemName: string;
  offeredQuantity: number;
  requestedItemId: string | null;
  requestedItemName: string;
  requestedQuantity: number;
  offeredItems: TradeItem[];
  requestedItems: TradeItem[];
  offeredCurrency: { unitId: string; amount: number }[];
  requestedCurrency: { unitId: string; amount: number }[];
  message: string;
  createdAt: string | null;
  updatedAt: string | null;
};

export type Battle = {
  id: string;
  status: BattleStatus;
  gridWidth: number;
  gridHeight: number;
  roundNumber: number;
  turnRevision: number;
  activeCharacterId: string | null;
  rosterOrder: string[];
  undoId?: string;
  undoLabel?: string;
};

export type Combatant = {
  id: string;
  battleId: string;
  characterId: string;
  x: number;
  y: number;
  currentHp: number;
  currentMana: number;
  initiative: number | null;
  statuses: CombatStatus[];
};

export type CombatStatus = {
  timed?: boolean;
  id: string;
  key: string;
  name: string;
  kind: 'permanent' | 'buff' | 'debuff';
  duration: number | null;
  amount: number;
};

export type CampaignState = {
  profile: Profile;
  classes: ClassTemplate[];
  characters: Character[];
  items: InventoryItem[];
  battle: Battle | null;
  combatants: Combatant[];
};
