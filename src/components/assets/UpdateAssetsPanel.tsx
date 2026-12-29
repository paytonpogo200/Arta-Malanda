'use client';

import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { Loader2, Pencil, RefreshCw, Save } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Modal } from '@/components/ui/Modal';
import { NumberInput } from '@/components/ui/NumberInput';
import { ColorField, SelectField, TextAreaField, TextField } from '@/components/ui/Field';
import { normalizeUpdateAssetsPayload, type UpdateAssetsPayload } from '@/features/assets/data';
import { ITEM_TYPES } from '@/features/inventory/data';
import { SPELL_SCHOOLS, SPELL_TYPES } from '@/features/spells/data';
import { useLiveRefresh } from '@/hooks/useLiveRefresh';
import { ATTRIBUTE_KEYS, ATTRIBUTE_LABELS, type BestiaryEntity, type ClassTemplate, type ItemCatalogEntry, type ItemRarity, type MarketProduct, type Spell } from '@/lib/types';
import { legacyRarityOptions, rarityOptions } from '@/lib/utils/rarity';
import { ItemCatalogPanel } from './ItemCatalogPanel';
import { ItemWorkbookPanel } from './ItemWorkbookPanel';
import { spellManaText } from '@/lib/utils/spells';

type EditorTarget =
  | { kind: 'class'; value: ClassTemplate }
  | { kind: 'product'; value: MarketProduct }
  | { kind: 'spell'; value: Spell }
  | { kind: 'bestiary'; value: BestiaryEntity };

const EMPTY_ASSETS: UpdateAssetsPayload = {
  classes: [],
  cities: [],
  vendors: [],
  itemCatalog: [],
  spells: [],
  lootPools: [],
  lootItems: [],
  bestiary: []
};

function endpointFor(target: EditorTarget) {
  if (target.kind === 'class') return `/api/assets/classes/${target.value.id}`;
  if (target.kind === 'product') return `/api/cities/products/${target.value.id}`;
  if (target.kind === 'spell') return `/api/assets/spells/${target.value.id}`;
  return `/api/bestiary/entities/${target.value.id}`;
}

function titleFor(target: EditorTarget) {
  if (target.kind === 'class') return `Edit ${target.value.name}`;
  if (target.kind === 'product') return `Edit ${target.value.name}`;
  if (target.kind === 'spell' && target.value.id === 'new') return 'Create spell';
  if (target.kind === 'spell') return `Edit ${target.value.name}`;
  return `Edit ${target.value.name}`;
}

function parsePassives(text: string) {
  return text.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
}

export function UpdateAssetsPanel() {
  const [view,setView] = useState<'other'|'catalog'|'workbook'>('catalog');
  const [assetCategory,setAssetCategory] = useState<'classes'|'stores'|'spells'|'bestiary'>('classes');
  const [assets, setAssets] = useState<UpdateAssetsPayload>(EMPTY_ASSETS);
  const [target, setTarget] = useState<EditorTarget | null>(null);
  const [draft, setDraft] = useState<Record<string, unknown>>({});
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');

  function updateCatalog(item: ItemCatalogEntry) {
    setAssets(current => ({
      ...current,
      itemCatalog: current.itemCatalog.some(entry => entry.id === item.id)
        ? current.itemCatalog.map(entry => entry.id === item.id ? item : entry)
        : [...current.itemCatalog,item]
    }));
  }

  const loadAssets = useCallback(async (showLoading = true) => {
    if (showLoading) setLoading(true);
    setError('');
    try {
      const response = await fetch('/api/assets', { cache: 'no-store' });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload.error ?? 'Assets could not be loaded.');
      setAssets(normalizeUpdateAssetsPayload(payload));
    } catch (loadError) {
      setError(loadError instanceof Error ? loadError.message : 'Assets could not be loaded.');
    } finally {
      if (showLoading) setLoading(false);
    }
  }, []);

  useLiveRefresh(['assets', 'cities', 'bestiary', 'spells', 'exploration'], () => loadAssets(false));

  useEffect(() => {
    void loadAssets();
  }, [loadAssets]);

  const productsByCity = useMemo(() => {
    return assets.cities.map((city) => ({
      city,
      vendors: assets.vendors.filter((vendor) => vendor.cityKey === city.key)
    }));
  }, [assets.cities, assets.vendors]);


  const bestiaryCategoryOptions = useMemo(() => {
    return Array.from(new Set(assets.bestiary.map((entity) => entity.category).filter(Boolean))).sort((a, b) => a.localeCompare(b));
  }, [assets.bestiary]);

  function openEditor(next: EditorTarget) {
    setTarget(next);
    if (next.kind === 'class') {
      setDraft({
        ...next.value,
        passivesText: next.value.passives.join('\n'),
        applyToCharacters: false
      });
      return;
    }
    setDraft(next.value);
  }

  async function saveTarget(event: FormEvent) {
    event.preventDefault();
    if (!target || saving) return;
    setSaving(true);
    setError('');
    try {
      const body = target.kind === 'class'
        ? { ...draft, passives: parsePassives(String(draft.passivesText ?? '')) }
        : draft;
      const response = await fetch(endpointFor(target), {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok) throw new Error(payload.error ?? 'Asset could not be saved.');
      const normalized = normalizeUpdateAssetsPayload(payload);
      if (normalized.classes.length || normalized.vendors.length || normalized.itemCatalog.length || normalized.spells.length || normalized.lootItems.length || normalized.bestiary.length) {
        setAssets(normalized);
      } else {
        await loadAssets(false);
      }
      setTarget(null);
    } catch (saveError) {
      setError(saveError instanceof Error ? saveError.message : 'Asset could not be saved.');
    } finally {
      setSaving(false);
    }
  }

  function updateDraft(key: string, value: unknown) {
    setDraft((current) => ({ ...current, [key]: value }));
  }

  return (
    <div className="grid gap-4">
      <Card>
        <div className="flex items-center justify-between gap-3">
          <div>
            <p className="eyebrow">Dungeon Master</p>
            <h2 className="mt-1 text-3xl font-black">Update Assets</h2>
          </div>
          <Button variant="secondary" className="p-3" onClick={() => void loadAssets()} aria-label="Refresh assets">
            <RefreshCw size={17} />
          </Button>
        </div>
        <nav className="mt-3 flex flex-wrap gap-2" aria-label="Asset views">
          {([['catalog','Item Catalog'],['workbook','Spreadsheet Management'],['other','Other Assets']] as const).map(([key,label])=><Button
            key={key} type="button" variant={view===key?'secondary':'ghost'} aria-pressed={view===key} onClick={()=>setView(key)}>{label}</Button>)}
        </nav>
        {error && <div className="mt-4 rounded-2xl border border-[var(--red)]/40 bg-[var(--red)]/10 p-3 text-sm text-[var(--red)]">{error}</div>}
      </Card>

      {loading ? (
        <Card>
          <div className="grid h-40 place-items-center text-[var(--muted)]"><Loader2 className="animate-spin" /></div>
        </Card>
      ) : view==='workbook' ? <ItemWorkbookPanel onApplied={()=>void loadAssets(false)} /> :
      view==='catalog' ? <ItemCatalogPanel items={assets.itemCatalog} classes={assets.classes} spells={assets.spells} onSaved={updateCatalog} /> : (
        <>
          <nav className="flex flex-wrap gap-2" aria-label="Other asset categories">
            {([['classes','Classes'],['stores','Stores by City'],['spells','Spells'],['bestiary','Bestiary']] as const).map(([key,label])=>
              <Button key={key} type="button" variant={assetCategory===key?'secondary':'ghost'} aria-pressed={assetCategory===key}
                onClick={()=>setAssetCategory(key)}>{label}</Button>)}
          </nav>
          {assetCategory==='classes' && <Card>
            <div className="rule-title mb-3"><h3 className="text-sm font-black uppercase tracking-wider">Classes</h3></div>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
              {assets.classes.map((entry) => (
                <AssetButton key={entry.id} title={entry.name} subtitle={`${entry.baseHp} HP · ${entry.baseMana} Mana · ${entry.inventorySlots} slots`} onClick={() => openEditor({ kind: 'class', value: entry })} />
              ))}
            </div>
          </Card>}

          {assetCategory==='stores' && <Card>
            <div className="rule-title mb-3"><h3 className="text-sm font-black uppercase tracking-wider">Stores by City</h3></div>
            <div className="grid gap-3">
              {productsByCity.map(({ city, vendors }) => (
                <details key={city.id} className="rounded-2xl border border-[var(--line)] bg-black/15">
                  <summary className="cursor-pointer list-none p-3 font-black">{city.name}</summary>
                  <div className="grid gap-3 border-t border-[var(--line)] p-3">
                    {vendors.map((vendor) => (
                      <div key={vendor.id}>
                        <p className="mb-2 text-xs font-black uppercase tracking-wide text-[var(--brass)]">{vendor.facility} · {vendor.name}</p>
                        <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
                          {vendor.products.map((product) => (
                            <AssetButton key={product.id} title={product.name} subtitle={`${product.rarity} · ${product.priceCoin} coin · ${product.stockQuantity ?? '∞'} stock`} onClick={() => openEditor({ kind: 'product', value: product })} />
                          ))}
                        </div>
                      </div>
                    ))}
                  </div>
                </details>
              ))}
            </div>
          </Card>}

          {assetCategory==='spells' && <Card>
            <div className="rule-title mb-3"><h3 className="text-sm font-black uppercase tracking-wider">Spells</h3>
              <Button type="button" variant="secondary" onClick={() => openEditor({
                kind: 'spell',
                value: { id: 'new', key: '', name: '', type: 'Utility', school: 'arcane', manaCost: 0,
                  manaLabel: '', summary: '', details: '', rarity: 'Common' }
              })}>Create spell</Button></div>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
              {assets.spells.map((entry) => (
                <AssetButton key={entry.id} title={entry.name} subtitle={`${entry.type} · ${spellManaText(entry)} · ${entry.rarity}`} onClick={() => openEditor({ kind: 'spell', value: entry })} />
              ))}
            </div>
          </Card>}


          {assetCategory==='bestiary' && <Card>
            <div className="rule-title mb-3"><h3 className="text-sm font-black uppercase tracking-wider">Bestiary</h3></div>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
              {assets.bestiary.map((entry) => (
                <AssetButton key={entry.id} title={entry.name} subtitle={`${entry.category} · ${entry.unlocked ? 'Visible' : 'Hidden'} · Wild ${entry.wildScore}`} onClick={() => openEditor({ kind: 'bestiary', value: entry })} />
              ))}
            </div>
          </Card>}
        </>
      )}

      {target && (
        <Modal title={titleFor(target)} onClose={() => setTarget(null)}>
          <form onSubmit={saveTarget} className="grid gap-3">
            {target.kind === 'class' && (
              <>
                <TextField value={String(draft.name ?? '')} onChange={(event) => updateDraft('name', event.target.value)} placeholder="Class name" />
                <div className="grid gap-2 sm:grid-cols-2">
                  <TextField value={String(draft.role ?? '')} onChange={(event) => updateDraft('role', event.target.value)} placeholder="Role" />
                  <TextField value={String(draft.armor ?? '')} onChange={(event) => updateDraft('armor', event.target.value)} placeholder="Armor" />
                </div>
                <TextAreaField rows={3} value={String(draft.identity ?? '')} onChange={(event) => updateDraft('identity', event.target.value)} placeholder="Identity" />
                <div className="grid gap-2 sm:grid-cols-5">
                  <label><span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">Health</span><NumberInput value={Number(draft.baseHp ?? 0)} onValueChange={(value) => updateDraft('baseHp', value)} /></label>
                  <label><span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">Mana</span><NumberInput value={Number(draft.baseMana ?? 0)} onValueChange={(value) => updateDraft('baseMana', value)} /></label>
                  <label><span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">Magic Resist</span><NumberInput value={Number(draft.baseMagicResist ?? 0)} onValueChange={(value) => updateDraft('baseMagicResist', value)} /></label>
                  <label><span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">Inventory</span><NumberInput value={Number(draft.inventorySlots ?? 0)} onValueChange={(value) => updateDraft('inventorySlots', value)} /></label>
                  <label><span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">Spells</span><NumberInput value={Number(draft.spellSlots ?? 0)} onValueChange={(value) => updateDraft('spellSlots', value)} /></label>
                </div>
                <ColorField aria-label="Class color" value={String(draft.tokenColor ?? '#9caf79')} onChange={(event) => updateDraft('tokenColor', event.target.value)} />
                <div className="grid gap-2 sm:grid-cols-3">
                  {ATTRIBUTE_KEYS.map((key) => {
                    const attrs = (draft.attributes ?? {}) as Record<string, number>;
                    return (
                      <label key={key}>
                        <span className="mb-1 block text-[10px] font-black uppercase text-[var(--muted)]">{ATTRIBUTE_LABELS[key]}</span>
                        <NumberInput value={Number(attrs[key] ?? 0)} onValueChange={(value) => updateDraft('attributes', { ...attrs, [key]: value })} />
                      </label>
                    );
                  })}
                </div>
                <TextAreaField rows={5} value={String(draft.passivesText ?? '')} onChange={(event) => updateDraft('passivesText', event.target.value)} placeholder="One passive per line" />
                <label className="flex items-center gap-2 rounded-xl border border-[var(--line)] bg-black/20 p-3 text-sm font-black">
                  <input type="checkbox" checked={Boolean(draft.applyToCharacters)} onChange={(event) => updateDraft('applyToCharacters', event.target.checked)} />
                  Apply these class stats/passives to existing characters of this class
                </label>
              </>
            )}

            {target.kind === 'product' && (
              <>
                <TextField value={String(draft.name ?? '')} onChange={(event) => updateDraft('name', event.target.value)} placeholder="Item name" />
                <TextAreaField rows={3} value={String(draft.description ?? '')} onChange={(event) => updateDraft('description', event.target.value)} placeholder="Description" />
                <div className="grid gap-2 sm:grid-cols-2">
                  <SelectField value={String(draft.type ?? 'misc')} onChange={(event) => updateDraft('type', event.target.value)}>{ITEM_TYPES.map((type) => <option key={type} value={type}>{type}</option>)}</SelectField>
                  <SelectField value={String(draft.rarity ?? 'Common')} onChange={(event) => updateDraft('rarity', event.target.value as ItemRarity)}>{rarityOptions.map((rarity) => <option key={rarity} value={rarity}>{rarity}</option>)}</SelectField>
                  <NumberInput value={Number(draft.priceCoin ?? 0)} onValueChange={(value) => updateDraft('priceCoin', value)} />
                  <NumberInput value={Number(draft.stockQuantity ?? 0)} disabled={draft.stockQuantity === null} onValueChange={(value) => updateDraft('stockQuantity', value)} />
                </div>
                <label className="flex items-start gap-3 rounded-xl border border-[var(--brass)]/30 bg-[var(--brass)]/10 p-3 text-sm font-black">
                  <input
                    type="checkbox"
                    className="mt-0.5 h-4 w-4 accent-[var(--brass)]"
                    checked={draft.stockQuantity === null}
                    onChange={(event) => updateDraft('stockQuantity', event.target.checked ? null : 1)}
                  />
                  <span>
                    <span className="block">Infinite stock</span>
                    <span className="mt-0.5 block text-xs font-bold text-[var(--muted)]">Overrides stock counts so purchases never reduce this listing.</span>
                  </span>
                </label>
                <label className="flex items-center gap-2 rounded-xl border border-[var(--line)] bg-black/20 p-3 text-sm font-black"><input type="checkbox" checked={Boolean(draft.available)} onChange={(event) => updateDraft('available', event.target.checked)} /> Available</label>
              </>
            )}


            {target.kind === 'spell' && (
              <>
                <TextField required value={String(draft.name ?? '')} onChange={(event) => updateDraft('name', event.target.value)} placeholder="Spell name" />
                <div className="grid gap-2 sm:grid-cols-4">
                  <SelectField value={String(draft.type ?? 'Utility')} onChange={(event) => updateDraft('type', event.target.value)}>{SPELL_TYPES.map((type) => <option key={type} value={type}>{type}</option>)}</SelectField>
                  <SelectField value={String(draft.school ?? 'arcane')} onChange={(event) => updateDraft('school', event.target.value)}>{SPELL_SCHOOLS.map((school) => <option key={school} value={school}>{school}</option>)}</SelectField>
                  <NumberInput value={Number(draft.manaCost ?? 0)} onValueChange={(value) => updateDraft('manaCost', value)} />
                  <SelectField value={String(draft.rarity ?? 'Common')} onChange={(event) => updateDraft('rarity', event.target.value as ItemRarity)}>{legacyRarityOptions.map((rarity) => <option key={rarity} value={rarity}>{rarity}</option>)}</SelectField>
                </div>
                <TextField value={String(draft.manaLabel ?? '')} onChange={(event) => updateDraft('manaLabel', event.target.value)} placeholder="Mana label" />
                <TextAreaField rows={3} value={String(draft.summary ?? '')} onChange={(event) => updateDraft('summary', event.target.value)} placeholder="Summary" />
                <TextAreaField rows={5} value={String(draft.details ?? '')} onChange={(event) => updateDraft('details', event.target.value)} placeholder="Details" />
              </>
            )}


            {target.kind === 'bestiary' && (
              <>
                <TextField value={String(draft.name ?? '')} onChange={(event) => updateDraft('name', event.target.value)} placeholder="Entity name" />
                <div className="grid gap-2 sm:grid-cols-3">
                  <SelectField value={String(draft.category ?? bestiaryCategoryOptions[0] ?? '')} onChange={(event) => updateDraft('category', event.target.value)}>
                    {bestiaryCategoryOptions.map((category) => <option key={category} value={category}>{category}</option>)}
                  </SelectField>
                  <NumberInput value={Number(draft.wildScore ?? 0)} onValueChange={(value) => updateDraft('wildScore', value)} />
                  <label className="flex items-center gap-2 rounded-xl border border-[var(--line)] bg-black/20 p-3 text-sm font-black"><input type="checkbox" checked={Boolean(draft.unlocked)} onChange={(event) => updateDraft('unlocked', event.target.checked)} /> Visible</label>
                </div>
                <div className="grid gap-2 sm:grid-cols-2">
                  <TextField value={String(draft.habitat ?? '')} onChange={(event) => updateDraft('habitat', event.target.value)} placeholder="Habitat" />
                  <TextField value={String(draft.temperament ?? '')} onChange={(event) => updateDraft('temperament', event.target.value)} placeholder="Temperament" />
                  <NumberInput value={Number(draft.hp ?? 0)} onValueChange={(value) => updateDraft('hp', value)} />
                  <NumberInput value={Number(draft.mana ?? 0)} onValueChange={(value) => updateDraft('mana', value)} />
                </div>
                <TextAreaField rows={3} value={String(draft.summary ?? '')} onChange={(event) => updateDraft('summary', event.target.value)} placeholder="Summary" />
                <TextAreaField rows={5} value={String(draft.details ?? '')} onChange={(event) => updateDraft('details', event.target.value)} placeholder="Details" />
              </>
            )}

            <Button variant="primary" disabled={saving} className="flex items-center justify-center gap-2">
              {saving ? <Loader2 size={16} className="animate-spin" /> : <Save size={16} />} Save asset
            </Button>
          </form>
        </Modal>
      )}
    </div>
  );
}

function AssetButton({ title, subtitle, onClick }: { title: string; subtitle: string; onClick: () => void }) {
  return (
    <button type="button" onClick={onClick} className="rounded-2xl border border-[var(--line)] bg-black/15 p-3 text-left transition hover:border-[var(--brass)] active:scale-[0.99]">
      <span className="flex items-start justify-between gap-2">
        <span className="min-w-0">
          <span className="block truncate font-black">{title}</span>
          <span className="mt-1 block truncate text-xs text-[var(--muted)]">{subtitle}</span>
        </span>
        <Pencil size={15} className="shrink-0 text-[var(--brass)]" />
      </span>
    </button>
  );
}
