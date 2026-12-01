'use client';

import { useMemo, useState } from 'react';
import { Archive, ArchiveRestore, Copy, Pencil, Plus, Search } from 'lucide-react';
import { ItemIcon } from '@/components/inventory/ItemIcon';
import { ItemInspection } from '@/components/inventory/ItemInspection';
import { ItemCreator } from '@/components/assets/ItemCreator';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Modal } from '@/components/ui/Modal';
import { SelectField, TextField } from '@/components/ui/Field';
import { matchesCatalogNameSearch } from '@/features/catalog/search';
import { ITEM_TYPES } from '@/features/inventory/data';
import { itemDesignView, startItemDesign } from '@/features/catalog/itemDesign';
import type { ClassTemplate, ItemCatalogEntry, Spell } from '@/lib/types';
import { rarityClass, rarityOptions } from '@/lib/utils/rarity';

const BATCH_SIZE = 36;
type EditMode = { kind: 'create' | 'edit' | 'duplicate'; source?: ItemCatalogEntry };

export function ItemCatalogPanel({ items, classes, spells, onSaved }: { items: ItemCatalogEntry[]; classes: ClassTemplate[]; spells: Spell[]; onSaved: (item: ItemCatalogEntry) => void }) {
  const [query, setQuery] = useState('');
  const [type, setType] = useState('');
  const [rarity, setRarity] = useState('');
  const [status, setStatus] = useState('active');
  const [sort, setSort] = useState('name');
  const [limit, setLimit] = useState(BATCH_SIZE);
  const [selectedId, setSelectedId] = useState('');
  const [editing, setEditing] = useState<EditMode | null>(null);
  const [notice, setNotice] = useState('');
  const [archiveConfirm, setArchiveConfirm] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const selected = items.find(item => item.id === selectedId);
  const results = useMemo(() => items.filter(item =>
    (!type || item.type === type) && (!rarity || item.rarity === rarity)
    && (status === 'all' || item.active === (status === 'active'))
    && matchesCatalogNameSearch(item, query)
  ).sort((a,b) => (sort === 'rarity' ? rarityOptions.indexOf(b.rarity) - rarityOptions.indexOf(a.rarity)
    : sort === 'category' ? a.category.localeCompare(b.category) : 0) || a.name.localeCompare(b.name)), [items,query,type,rarity,status,sort]);

  function openEditor(kind: EditMode['kind'], source?: ItemCatalogEntry) {
    setEditing({ kind, source });
    setError('');setNotice('');
  }

  async function save(patch: Record<string, unknown>, itemId?: string) {
    if (saving) return;
    setSaving(true);
    setError('');
    try {
      const response = await fetch(itemId ? `/api/assets/items/${itemId}` : '/api/assets/items', {
        method: itemId ? 'PATCH' : 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(patch)
      });
      const data = await response.json();
      if (!response.ok || !data.item?.id) throw new Error(data.error ?? 'Catalog definition could not be saved.');
      onSaved(data.item);
      setSelectedId(data.item.id);
      setEditing(null);
      setArchiveConfirm(false);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Catalog definition could not be saved.');
    } finally { setSaving(false); }
  }


  return <Card>
    <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
      <h3 className="text-xl font-black">Item Catalog</h3>
      <Button type="button" variant="primary" className="inline-flex items-center gap-2" onClick={() => openEditor('create')}><Plus size={16} /> Create item</Button>
    </div>
    <div className="mb-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-5">
      <label className="item-catalog-search relative min-w-0"><Search size={16} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-[var(--muted)]" /><TextField aria-label="Search items" placeholder="Search items" value={query} onChange={event => { setQuery(event.target.value); setLimit(BATCH_SIZE); }} /></label>
      <SelectField aria-label="Filter by type" value={type} onChange={event => { setType(event.target.value); setLimit(BATCH_SIZE); }}><option value="">All types</option>{ITEM_TYPES.map(entry => <option key={entry}>{entry}</option>)}</SelectField>
      <SelectField aria-label="Filter by rarity" value={rarity} onChange={event => { setRarity(event.target.value); setLimit(BATCH_SIZE); }}><option value="">All rarities</option>{rarityOptions.map(entry => <option key={entry}>{entry}</option>)}</SelectField>
      <SelectField aria-label="Catalog status" value={status} onChange={event => { setStatus(event.target.value); setLimit(BATCH_SIZE); }}><option value="active">Active</option><option value="archived">Archived</option><option value="all">All statuses</option></SelectField>
      <SelectField aria-label="Sort items" value={sort} onChange={event => { setSort(event.target.value); setLimit(BATCH_SIZE); }}><option value="name">Name A-Z</option><option value="rarity">Highest rarity</option><option value="category">Category</option></SelectField>
    </div>
    {notice && <p role="status" className="mb-3 text-sm text-[var(--teal)]">{notice}</p>}
    {results.length ? <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">{results.slice(0,limit).map(item =>
      <button type="button" key={item.id} className={`${rarityClass(item.rarity)} flex min-w-0 items-center gap-3 rounded-lg border p-3 text-left hover:brightness-110`} onClick={() => { setError(''); setArchiveConfirm(false); setSelectedId(item.id); }}>
        <span className="ascendant-accent relative shrink-0 text-[var(--brass)]"><ItemIcon type={item.visualIcon ?? item.type} size={19} /></span>
        <span className="relative min-w-0 break-words"><strong className="item-rarity-name block">{item.name}</strong><span className="item-rarity-label text-xs text-[var(--paper)]">{item.rarity} · {item.type}{!item.active ? ' · Archived' : ''}</span></span>
      </button>
    )}</div> : <p className="py-5 text-sm text-[var(--muted)]">No items match these filters.</p>}
    {results.length > limit && <Button type="button" className="mt-3" onClick={() => setLimit(limit+BATCH_SIZE)}>Show more ({results.length-limit})</Button>}

    {selected && !editing && <Modal title={selected.name} onClose={() => { if (!saving) setSelectedId(''); }}>
      <div className="grid gap-4">
        <ItemInspection item={itemDesignView(startItemDesign('edit',selected),1,spells)} classes={classes} spells={spells} />
        {!selected.active && <p className="text-sm text-[var(--muted)]">Archived</p>}
        <dl className="grid grid-cols-2 gap-x-3 gap-y-1 text-sm">
          {selected.material && <><dt>Material</dt><dd className="break-words">{selected.material}</dd></>}
          <dt>Quantity step</dt><dd>{selected.quantityStep}</dd><dt>Stacking</dt><dd>{selected.stackable && !['pet','storage','book','spell book'].includes(selected.type) ? 'Stackable' : 'Individual'}</dd>
          {selected.type==='storage' && <><dt>Capacity</dt><dd>{selected.storageCapacity}</dd></>}
          {selected.isTwoHanded && <><dt>Handedness</dt><dd>Two-handed</dd></>}
          {(selected.canBeEnhanced || selected.canBeEnchanted) && <><dt>Forge</dt><dd>{[selected.canBeEnhanced && 'Enhance',selected.canBeEnchanted && 'Enchant'].filter(Boolean).join(' · ')}</dd></>}
        </dl>
        {error && <p role="alert" className="text-sm text-[var(--red)]">{error}</p>}
        {archiveConfirm ? <div className="flex flex-wrap items-center gap-2"><p className="w-full text-sm">Archive this definition? Existing copies keep their link and remain usable.</p>
          <Button type="button" onClick={() => setArchiveConfirm(false)} disabled={saving}>Cancel</Button>
          <Button type="button" variant="danger" disabled={saving} onClick={() => void save({active:false,expectedRevision:selected.revision ?? 0},selected.id)}>Archive definition</Button>
        </div> : <div className="grid grid-cols-3 gap-2">
          <Button type="button" aria-label="Edit item" title="Edit item" onClick={() => openEditor('edit',selected)}><Pencil size={17} className="mx-auto" /></Button>
          <Button type="button" aria-label="Duplicate item" title="Duplicate item" disabled={selected.type==='currency'} onClick={() => openEditor('duplicate',selected)}><Copy size={17} className="mx-auto" /></Button>
          <Button type="button" aria-label={selected.active ? 'Archive item' : 'Restore item'} title={selected.active ? 'Archive item' : 'Restore item'} disabled={saving} onClick={() => selected.active ? setArchiveConfirm(true) : void save({active:true,expectedRevision:selected.revision ?? 0},selected.id)}>{selected.active ? <Archive size={17} className="mx-auto" /> : <ArchiveRestore size={17} className="mx-auto" />}</Button>
        </div>}
      </div>
    </Modal>}

    {editing && <ItemCreator mode={editing.kind} source={editing.source} classes={classes} spells={spells}
      onClose={() => setEditing(null)} onSaved={({definition,item}) => {
        if (definition) { onSaved(definition);setSelectedId(definition.id); }
        else if (item) { setSelectedId('');setNotice(`${item.name} added to inventory.`); }
        setEditing(null);
      }} />}
  </Card>;
}
