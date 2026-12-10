'use client';

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import { ChevronLeft, ChevronRight, Gift, Package, Pencil, Plus, Trash2 } from 'lucide-react';
import { ItemCreator } from '@/components/assets/ItemCreator';
import { ItemInspection } from '@/components/inventory/ItemInspection';
import { InventorySlot } from '@/components/inventory/InventorySlot';
import { Button } from '@/components/ui/Button';
import { SelectField, TextField } from '@/components/ui/Field';
import { Modal } from '@/components/ui/Modal';
import { normalizeUpdateAssetsPayload, type UpdateAssetsPayload } from '@/features/assets/data';
import { campaignJson, requestCampaignTool } from '@/features/campaign-tools/client';
import { normalizeLedgerPayload } from '@/features/characters/data';
import { itemDisplayName } from '@/features/catalog/exaltedWeapon';
import { matchesCatalogNameSearch } from '@/features/catalog/search';
import { normalizeInventoryItem } from '@/features/inventory/data';
import { itemTypeLabel } from '@/features/inventory/itemDetails';
import { useLiveRefresh } from '@/hooks/useLiveRefresh';
import type { Character, InventoryItem } from '@/lib/types';

type Inventory = { id: string; name: string; capacity: number };
type Payload = { inventories: Inventory[]; selectedId: string | null; items: unknown[] };
type Action = 'save' | 'catalog' | 'move' | 'remove' | 'gift';
type GiftDraft = { itemId: string; characterId: string; quantity: string; review: boolean; requestId: string };
const empty: Payload = { inventories: [], selectedId: null, items: [] };

export function DmInventoriesHub() {
  const [open, setOpen] = useState(false);
  const [state, setState] = useState<Payload>(empty);
  const [assets, setAssets] = useState<UpdateAssetsPayload | null>(null);
  const [characters, setCharacters] = useState<Character[]>([]);
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [settings, setSettings] = useState<Inventory | null>(null);
  const [slot, setSlot] = useState<number | null>(null);
  const [wizard, setWizard] = useState<'create' | 'edit' | null>(null);
  const [query, setQuery] = useState('');
  const [catalogId, setCatalogId] = useState('');
  const [quantity, setQuantity] = useState('1');
  const [gift, setGift] = useState<GiftDraft | null>(null);
  const [remove, setRemove] = useState(false);
  const [moveSlot, setMoveSlot] = useState('');
  const pending = useRef(false);
  const generation = useRef(0);
  const selected = state.inventories.find(entry => entry.id === state.selectedId);
  const activeIndex = state.inventories.findIndex(entry => entry.id === state.selectedId);
  const items = useMemo(() => state.items.map(normalizeInventoryItem), [state.items]);
  const rootItems = useMemo(() => new Map(items.filter(item => !item.parentItemId).map(item => [item.slotIndex, item])), [items]);
  const item = slot === null ? undefined : rootItems.get(slot);
  const itemName = item ? itemDisplayName(item) : '';
  const catalog = assets?.itemCatalog.filter(entry => entry.active && entry.type !== 'currency') ?? [];
  const catalogItem = catalog.find(entry => entry.id === catalogId);
  const catalogStackable = catalogItem?.stackable && !['pet', 'storage', 'book', 'spell book'].includes(catalogItem.type);
  const matches = catalog.filter(entry => matchesCatalogNameSearch(entry, query)).slice(0, 60);
  const recipient = characters.find(entry => entry.id === gift?.characterId);

  const load = useCallback(async (id?: string | null, foreground = false) => {
    if (pending.current) return;
    const requestId = ++generation.current;
    if (foreground) { setLoading(true); setError(''); }
    try {
      const response = await requestCampaignTool<Payload>(`/api/dm-inventories${id ? `?id=${encodeURIComponent(id)}` : ''}`);
      if (generation.current === requestId) setState(response);
    } catch (cause) {
      if (generation.current === requestId) setError((cause as Error).message);
    } finally {
      if (generation.current === requestId) setLoading(false);
    }
  }, []);
  useLiveRefresh(['dm-inventories'], () => { if (!loading && !wizard && slot === null && !settings) void load(state.selectedId); }, { enabled: open });

  useEffect(() => {
    if (!open) return;
    const abort = new AbortController();
    void Promise.all([
      requestCampaignTool<unknown>('/api/assets', { signal: abort.signal }),
      requestCampaignTool<unknown>('/api/characters/ledger', { signal: abort.signal })
    ]).then(([source, roster]) => {
      setAssets(normalizeUpdateAssetsPayload(source));
      const ledger = normalizeLedgerPayload(roster);
      const players = new Set(ledger.profiles.filter(profile => profile.role === 'player').map(profile => profile.id));
      setCharacters(ledger.characters.filter(entry => entry.kind === 'player' && entry.ownerUserId && players.has(entry.ownerUserId)));
    }).catch(cause => { if (!abort.signal.aborted) setError((cause as Error).message); });
    return () => abort.abort();
  }, [open]);

  async function run(action: Action, details: Record<string, unknown>, id = state.selectedId) {
    if (pending.current || loading) return false;
    pending.current = true;
    generation.current += 1;
    setBusy(true); setError(''); setNotice('');
    try {
      setState(await requestCampaignTool<Payload>('/api/dm-inventories', campaignJson({ action, id, details })));
      return true;
    } catch (cause) {
      setError((cause as Error).message);
      return false;
    } finally {
      pending.current = false;
      setBusy(false);
    }
  }

  function clearSelection() {
    setSlot(null); setGift(null); setRemove(false); setMoveSlot('');
  }

  function close() {
    if (pending.current) return;
    generation.current += 1;
    setLoading(false); setOpen(false); setSettings(null); clearSelection();
  }

  function openSlot(index: number) {
    clearSelection(); setSlot(index); setQuery(''); setCatalogId(''); setQuantity('1'); setError(''); setNotice('');
  }

  function navigate(id?: string) {
    if (!id || busy || loading) return;
    clearSelection(); setSettings(null); setNotice('');
    void load(id, true);
  }

  function startGift(entry: InventoryItem) {
    setGift({ itemId: entry.id, characterId: '', quantity: String(entry.stackable ? entry.quantity : 1), review: false, requestId: crypto.randomUUID() });
    setRemove(false);
  }

  async function confirmGift(event: FormEvent) {
    event.preventDefault();
    if (!gift || !recipient || !item) return;
    if (!gift.review) { setGift({ ...gift, review: true }); return; }
    const sent = await run('gift', { ...gift, quantity: Number(gift.quantity) });
    if (sent) {
      clearSelection();
      setNotice(`${gift.quantity} ${itemDisplayName(item)} sent to ${recipient.name}.`);
    }
  }

  async function saveSettings(event: FormEvent) {
    event.preventDefault();
    if (settings && await run('save', { name: settings.name, capacity: settings.capacity }, settings.id || null)) setSettings(null);
  }

  return <>
    <Button type="button" className="inline-flex items-center gap-2 p-3" aria-label="DM Inventories" title="DM Inventories"
      onClick={() => { setOpen(true); void load(state.selectedId, true); }}>
      <Package size={18} className="shrink-0" /><span className="hidden lg:inline">DM Inventories</span>
    </Button>
    {open && !wizard && <Modal size="wide" title={slot !== null ? item ? itemName : `Add item to slot ${slot + 1}` : 'DM Inventories'}
      onClose={slot !== null ? () => { if (!pending.current) clearSelection(); } : close}>
      <div className="grid min-w-0 gap-4">
        {error && <p role="alert" className="break-words text-sm text-[var(--red)]">{error}</p>}
        {notice && <p role="status" className="break-words text-sm text-[var(--teal)]">{notice}</p>}
        {slot === null ? <>
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--line)] pb-3">
            {selected && <div className="grid w-full min-w-0 items-center gap-2 sm:w-auto grid-cols-[auto_minmax(0,1fr)_auto] sm:grid-cols-[auto_minmax(0,1fr)_auto_auto]">
              <Button type="button" disabled={busy || loading || activeIndex < 1} className="p-2" aria-label="Previous inventory" title="Previous inventory"
                onClick={() => navigate(state.inventories[activeIndex - 1]?.id)}><ChevronLeft size={18} /></Button>
              <SelectField aria-label="Inventory" className="min-w-0 sm:max-w-xs" value={selected.id} disabled={busy || loading}
                onChange={event => navigate(event.target.value)}>{state.inventories.map(entry => <option key={entry.id} value={entry.id}>{entry.name}</option>)}</SelectField>
              <Button type="button" disabled={busy || loading || activeIndex >= state.inventories.length - 1} className="p-2" aria-label="Next inventory" title="Next inventory"
                onClick={() => navigate(state.inventories[activeIndex + 1]?.id)}><ChevronRight size={18} /></Button>
              <span className="col-span-3 justify-self-center whitespace-nowrap text-sm text-[var(--muted)] sm:col-span-1">{activeIndex + 1} / {state.inventories.length}</span>
            </div>}
            <div className="flex flex-wrap gap-2">
              {selected && <Button type="button" disabled={busy || loading} onClick={() => setSettings({ ...selected })}><Pencil size={15} className="mr-1 inline" /> Settings</Button>}
              <Button type="button" variant="primary" disabled={busy || loading} onClick={() => setSettings({ id: '', name: '', capacity: 12 })}><Plus size={16} className="mr-1 inline" /> Inventory</Button>
            </div>
          </div>
          {settings && <form onSubmit={saveSettings} className="grid min-w-0 gap-2 rounded-lg border border-[var(--line)] p-3">
            <div className="grid gap-2 sm:grid-cols-[1fr_8rem]">
              <label className="grid gap-1 text-sm">Inventory name<TextField required maxLength={80} value={settings.name} onChange={event => setSettings({ ...settings, name: event.target.value })} /></label>
              <label className="grid gap-1 text-sm">Slots<TextField type="number" required min={1} max={500} value={settings.capacity} onChange={event => setSettings({ ...settings, capacity: Number(event.target.value) })} /></label>
            </div>
            <div className="flex justify-end gap-2"><Button type="button" disabled={busy} onClick={() => setSettings(null)}>Cancel</Button><Button type="submit" variant="primary" disabled={busy}>Save inventory</Button></div>
          </form>}
          {loading ? <p role="status">Loading inventory...</p> : selected ? <>
            <div className="flex flex-wrap items-baseline justify-between gap-2">
              <h4 className="min-w-0 break-words text-xl font-black">{selected.name}</h4>
              <span className="text-sm text-[var(--muted)]">{rootItems.size} / {selected.capacity} slots</span>
            </div>
            <div className="grid min-w-0 grid-cols-2 gap-2 min-[370px]:grid-cols-3 sm:grid-cols-5 lg:grid-cols-7">
              {Array.from({ length: selected.capacity }, (_, index) => <InventorySlot key={index} slot={index} item={rootItems.get(index)}
                canEdit={!busy} canAdd={!busy} onOpen={() => openSlot(index)} onDropItem={itemId => { void run('move', { itemId, slotIndex: index }); }} />)}
            </div>
          </> : !error && <p className="text-[var(--muted)]">No DM inventories yet.</p>}
        </> : !item ? <>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <TextField aria-label="Search item catalog" placeholder="Search item catalog" value={query} onChange={event => setQuery(event.target.value)} />
            <Button type="button" disabled={!assets || busy} onClick={() => setWizard('create')}><Plus size={16} className="mr-1 inline" /> Create one-off</Button>
          </div>
          <div className="thin-scrollbar grid max-h-72 overflow-y-auto divide-y divide-[var(--line)] rounded-lg border border-[var(--line)]">
            {!assets ? <p className="p-3 text-sm text-[var(--muted)]">Loading catalog...</p> : matches.length ? matches.map(entry => <button type="button" key={entry.id}
              aria-pressed={catalogId === entry.id} onClick={() => { setCatalogId(entry.id); setQuantity(String(entry.quantityStep)); }}
              className={`min-w-0 break-words p-2 text-left ${catalogId === entry.id ? 'bg-[var(--brass)]/15' : 'hover:bg-white/5'}`}>
              <strong>{itemDisplayName(entry)}</strong><span className="ml-2 text-xs text-[var(--muted)]">{entry.rarity} · {itemTypeLabel(entry.type)}</span>
            </button>) : <p className="p-3 text-sm text-[var(--muted)]">No items found.</p>}
          </div>
          {catalogItem && <form className="flex flex-wrap items-end justify-end gap-2" onSubmit={async event => {
            event.preventDefault();
            if (await run('catalog', { catalogItemId: catalogItem.id, slotIndex: slot, quantity: catalogStackable ? Number(quantity) : 1 })) clearSelection();
          }}>
            {catalogStackable && <label className="grid gap-1 text-sm">Quantity<TextField inputMode="decimal" type="number" required min={catalogItem.quantityStep} step={catalogItem.quantityStep} value={quantity} onChange={event => setQuantity(event.target.value)} /></label>}
            <Button type="submit" variant="primary" disabled={busy}>Add catalog item</Button>
          </form>}
        </> : <>
          <ItemInspection item={item} classes={assets?.classes ?? []} spells={assets?.spells ?? []} />
          <div className="flex flex-wrap gap-2">
            <Button type="button" variant="primary" disabled={busy} onClick={() => startGift(item)}><Gift size={16} className="mr-1 inline" /> Gift item</Button>
            <Button type="button" disabled={busy || !assets} onClick={() => setWizard('edit')}><Pencil size={16} className="mr-1 inline" /> Edit individual item</Button>
            <Button type="button" variant="danger" disabled={busy} onClick={() => { setRemove(true); setGift(null); }}><Trash2 size={16} className="mr-1 inline" /> Remove item</Button>
          </div>
          {remove && <div className="grid gap-2 border-t border-[var(--line)] pt-3">
            <p>Remove {itemName} from {selected?.name}?</p><div className="flex gap-2">
              <Button type="button" disabled={busy} onClick={() => setRemove(false)}>Cancel</Button>
              <Button type="button" variant="danger" disabled={busy} onClick={async () => { if (await run('remove', { itemId: item.id })) clearSelection(); }}>Confirm removal</Button>
            </div>
          </div>}
          {gift && <form onSubmit={confirmGift} className="grid gap-3 border-t border-[var(--line)] pt-3">
            {!gift.review ? <>
              <label className="grid gap-1 text-sm">Recipient<SelectField aria-label="Recipient" required value={gift.characterId} onChange={event => setGift({ ...gift, characterId: event.target.value })}>
                <option value="">Choose a character</option>{characters.map(entry => <option key={entry.id} value={entry.id}>{entry.name}</option>)}</SelectField></label>
              {item.stackable && <label className="grid gap-1 text-sm">Gift quantity<TextField type="number" required min={item.quantityStep ?? 1} step={item.quantityStep ?? 1} max={item.quantity}
                value={gift.quantity} onChange={event => setGift({ ...gift, quantity: event.target.value })} /></label>}
            </> : <p><strong>{gift.quantity} × {itemName}</strong> to <strong>{recipient?.name}</strong></p>}
            <div className="flex flex-wrap gap-2">
              <Button type="button" disabled={busy} onClick={() => gift.review ? setGift({ ...gift, review: false }) : setGift(null)}>{gift.review ? 'Back' : 'Cancel'}</Button>
              <Button type="submit" variant="primary" disabled={busy || !recipient}>{gift.review ? 'Confirm gift' : 'Review gift'}</Button>
            </div>
          </form>}
          {!gift && !remove && <form className="flex flex-wrap items-end gap-2 border-t border-[var(--line)] pt-3" onSubmit={async event => {
            event.preventDefault();
            if (await run('move', { itemId: item.id, slotIndex: Number(moveSlot) - 1 })) clearSelection();
          }}><label className="grid gap-1 text-sm">Move to slot<TextField type="number" required min={1} max={selected?.capacity} value={moveSlot} onChange={event => setMoveSlot(event.target.value)} /></label>
            <Button type="submit" disabled={busy}>Move item</Button></form>}
        </>}
      </div>
    </Modal>}
    {open && wizard && selected && slot !== null && assets && <ItemCreator mode={wizard} instance={wizard === 'edit' ? item : undefined}
      initialPersistence="one-off" destination={{ dmInventoryId: selected.id, slotIndex: slot, label: selected.name }}
      classes={assets.classes} spells={assets.spells} characters={characters}
      onClose={() => setWizard(null)} onSaved={() => { setWizard(null); clearSelection(); void load(selected.id, true); }} />}
  </>;
}
