'use client';

import { useRef, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Modal } from '@/components/ui/Modal';
import { SelectField, TextField } from '@/components/ui/Field';
import type { Character, City } from '@/lib/types';
import { CharacterAvatar } from './CharacterAvatar';

export function PartyTravelDialog({ characters, cities, onClose, onTravel }: {
  characters: Character[];
  cities: City[];
  onClose: () => void;
  onTravel: () => Promise<void>;
}) {
  const [selected, setSelected] = useState(() => new Set(characters.map(character => character.id)));
  const [destination, setDestination] = useState('');
  const [search, setSearch] = useState('');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const pending = useRef(false);
  const destinations = [{ key: 'wild', name: 'Wild' }, ...cities.filter(city => city.key !== 'wild')];
  const chosen = destinations.find(city => city.key === destination);
  const traveling = characters.filter(character => selected.has(character.id));

  async function travel() {
    if (!chosen || !traveling.length || pending.current) return;
    pending.current = true;
    setSaving(true);
    setError('');
    try {
      const response = await fetch('/api/characters/travel', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ destinationKey: chosen.key, characterIds: traveling.map(character => character.id) })
      });
      const payload = await response.json();
      if (!response.ok) throw new Error(payload.error ?? 'The party could not travel.');
      await onTravel();
      onClose();
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : 'The party could not travel.');
    } finally {
      pending.current = false;
      setSaving(false);
    }
  }

  return <Modal title="Party Travel" onClose={() => { if (!pending.current) onClose(); }} footer={
    <div className="flex flex-wrap justify-end gap-2">
      <Button variant="secondary" onClick={onClose} disabled={saving}>Cancel</Button>
      <Button variant="primary" disabled={saving || !chosen || !traveling.length} onClick={() => void travel()}>{saving ? 'Moving party...' : 'Confirm Travel'}</Button>
    </div>
  }>
    <div className="grid gap-4">
      <label className="grid gap-2 text-sm font-bold">Destination
        {destinations.length > 8 && <TextField aria-label="Search destinations" placeholder="Search destinations" value={search} onChange={event => setSearch(event.target.value)} />}
        <SelectField value={destination} disabled={saving} onChange={event => setDestination(event.target.value)}>
          <option value="">Choose a location</option>
          {destinations.filter(city => city.key === destination || city.name.toLowerCase().includes(search.trim().toLowerCase()))
            .map(city => <option key={city.key} value={city.key}>{city.name}</option>)}
        </SelectField>
      </label>
      <fieldset disabled={saving} className="grid gap-2">
        <legend className="font-black">Travelers</legend>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="text-sm text-[var(--muted)]">{traveling.length} selected</span>
          <div className="flex flex-wrap gap-2">
            <Button variant="secondary" onClick={() => setSelected(new Set(characters.map(character => character.id)))}>Select All</Button>
            <Button variant="secondary" onClick={() => setSelected(new Set())}>Deselect All</Button>
          </div>
        </div>
        <div className="thin-scrollbar grid max-h-[32dvh] gap-1 overflow-y-auto">
          {characters.map(character => <label key={character.id} className="flex min-w-0 items-center gap-3 rounded-md border border-[var(--line)] px-3 py-2">
            <input type="checkbox" checked={selected.has(character.id)} onChange={event => {
              const included = event.target.checked;
              setSelected(current => {
                const next = new Set(current);
                if (included) next.add(character.id); else next.delete(character.id);
                return next;
              });
            }} />
            <CharacterAvatar character={character} className="h-8 w-8" />
            <span className="min-w-0 break-words text-sm font-bold">{character.name}<span className="block text-xs font-normal text-[var(--muted)]">{character.locationName}</span></span>
          </label>)}
        </div>
      </fieldset>
      <dl className="grid grid-cols-2 gap-x-3 gap-y-1 border-t border-[var(--line)] pt-3 text-sm">
        <dt>Destination</dt><dd className="break-words text-right font-bold">{chosen?.name ?? 'Not selected'}</dd>
        <dt>Traveling</dt><dd className="text-right font-bold">{traveling.length}</dd>
        <dt>Remaining Behind</dt><dd className="text-right font-bold">{characters.length - traveling.length}</dd>
      </dl>
      {error && <p role="alert" className="text-sm text-[var(--red)]">{error}</p>}
    </div>
  </Modal>;
}
