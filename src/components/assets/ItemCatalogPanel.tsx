'use client';

import { itemDisplayName } from '@/features/catalog/exaltedWeapon';
import { useMemo, useState } from 'react';
import { Archive, ArchiveRestore, ChevronLeft, ChevronRight, Copy, Pencil, Plus, Search } from 'lucide-react';
import { ItemIcon } from '@/components/inventory/ItemIcon';
import { ItemInspection } from '@/components/inventory/ItemInspection';
import { ItemCreator } from '@/components/assets/ItemCreator';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Modal } from '@/components/ui/Modal';
import { SelectField, TextField } from '@/components/ui/Field';
import { matchesCatalogNameSearch } from '@/features/catalog/search';
import { ITEM_TYPES } from '@/features/inventory/data';
import { itemTypeLabel } from '@/features/inventory/itemDetails';
import { itemDesignView, startItemDesign } from '@/features/catalog/itemDesign';
import type { ClassTemplate, ItemCatalogEntry, Spell } from '@/lib/types';
import { rarityClass, rarityOptions } from '@/lib/utils/rarity';

const PAGE_SIZE = 16;
type EditMode = { kind: 'create' | 'edit' | 'duplicate'; source?: ItemCatalogEntry };

export function ItemCatalogPanel({ items, classes, spells, onSaved }: { items: ItemCatalogEntry[]; classes: ClassTemplate[]; spells: Spell[]; onSaved: (item: ItemCatalogEntry) => void }) {
  const [query, setQuery] = useState('');
  const [type, setType] = useState('');
  const [rarity, setRarity] = useState('');
  const [status, setStatus] = useState('active');
  const [sort, setSort] = useState('name');
  const [page, setPage] = useState(0);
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
    : sort === 'type' ? a.type.localeCompare(b.type) : 0) || a.name.localeCompare(b.name)), [items,query,type,rarity,status,sort]);
  const lastPage=Math.max(0,Math.ceil(results.length/PAGE_SIZE)-1);
  const currentPage=Math.min(page,lastPage);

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
    <div className="mb-4 grid gap-2 grid-cols-2 lg:grid-cols-[2fr_repeat(4,1fr)_auto]">
      <label className="item-catalog-search relative min-w-0 col-span-2 lg:col-span-1"><Search size={16} className="pointer-events-none absolute left-3 top-1/2 -translate-y-1/2 text-[var(--muted)]" /><TextField aria-label="Search items" placeholder="Search items" value={query} onChange={event => { setQuery(event.target.value); setPage(0); }} /></label>
      <SelectField aria-label="Filter by type" value={type} onChange={event => { setType(event.target.value); setPage(0); }}><option value="">All types</option>{ITEM_TYPES.map(entry => <option key={entry} value={entry}>{itemTypeLabel(entry)}</option>)}</SelectField>
      <SelectField aria-label="Filter by rarity" value={rarity} onChange={event => { setRarity(event.target.value); setPage(0); }}><option value="">All rarities</option>{rarityOptions.map(entry => <option key={entry}>{entry}</option>)}</SelectField>
      <SelectField aria-label="Catalog status" value={status} onChange={event => { setStatus(event.target.value); setPage(0); }}><option value="active">Active</option><option value="archived">Archived</option><option value="all">All statuses</option></SelectField>
      <SelectField aria-label="Sort items" value={sort} onChange={event => { setSort(event.target.value); setPage(0); }}><option value="name">Name A-Z</option><option value="rarity">Highest rarity</option><option value="type">Item type</option></SelectField>
      <Button type="button" variant="ghost" onClick={()=>{setQuery('');setType('');setRarity('');setStatus('active');setSort('name');setPage(0);}}>Clear filters</Button>
    </div>
    {notice && <p role="status" className="mb-3 text-sm text-[var(--teal)]">{notice}</p>}
    {results.length ? <div className="divide-y divide-[var(--line)] border-y border-[var(--line)]">{results.slice(currentPage*PAGE_SIZE,(currentPage+1)*PAGE_SIZE).map(item =>
      <button type="button" key={item.id} className="flex w-full min-w-0 items-center gap-3 px-2 py-2 text-left hover:bg-white/5" onClick={() => { setError(''); setArchiveConfirm(false); setSelectedId(item.id); }}>
        <span className={`${rarityClass(item.rarity)} grid h-9 w-9 shrink-0 place-items-center rounded-md border text-[var(--paper)]`}><ItemIcon type={item.visualIcon ?? item.type} size={18} /></span>
        <span className="min-w-0 flex-1 break-words"><strong className="block">{itemDisplayName(item)}</strong><span className="text-xs text-[var(--muted)]">{item.rarity} · {itemTypeLabel(item.type)}</span></span>
        <span className="shrink-0 text-xs text-[var(--muted)]">{item.active?'Active':'Archived'}</span><ChevronRight className="shrink-0 text-[var(--brass)]" size={15}/>
      </button>
    )}</div> : <p className="py-5 text-sm text-[var(--muted)]">No items match these filters.</p>}
    {results.length>0 && <nav aria-label="Catalog pages" className="mt-3 flex items-center justify-between gap-2">
      <Button type="button" aria-label="Previous catalog page" disabled={currentPage===0} onClick={()=>setPage(currentPage-1)}><ChevronLeft size={17}/></Button>
      <span role="status" className="text-sm text-[var(--muted)]">Page {currentPage+1} of {lastPage+1} · {results.length} items</span>
      <Button type="button" aria-label="Next catalog page" disabled={currentPage===lastPage} onClick={()=>setPage(currentPage+1)}><ChevronRight size={17}/></Button>
    </nav>}

    {selected && !editing && <Modal title={itemDisplayName(selected)} onClose={() => { if (!saving) setSelectedId(''); }}>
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
        else if (item) { setSelectedId('');setNotice(`${itemDisplayName(item)} added to inventory.`); }
        setEditing(null);
      }} />}
  </Card>;
}
