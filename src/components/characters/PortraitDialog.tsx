'use client';

import { useEffect, useRef, useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Modal } from '@/components/ui/Modal';
import { PORTRAIT_IMAGE_TYPES, PORTRAIT_SOURCE_BYTES, PORTRAIT_SOURCE_MEGABYTES } from '@/features/characters/portraitLimits';
import { preparePortraitUpload } from '@/features/characters/portraitUpload';
import type { Character } from '@/lib/types';
import { CharacterAvatar } from './CharacterAvatar';

export function PortraitDialog({ character, onSaved, onClose }: {
  character: Character;
  onSaved: (character: Character) => void;
  onClose: () => void;
}) {
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState('');
  const [previewReady, setPreviewReady] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const pending = useRef(false);
  const previewImage = useRef<HTMLImageElement>(null);

  useEffect(() => () => { if (preview) URL.revokeObjectURL(preview); }, [preview]);

  async function save(remove = false) {
    const image = previewImage.current;
    if (pending.current || (!remove && (!file || !previewReady || !image))) return;
    pending.current = true;
    setSaving(true);
    setError('');
    try {
      const form = new FormData();
      if (!remove && file && image) form.set('image', await preparePortraitUpload(file, image));
      const response = await fetch(`/api/characters/${character.id}/portrait`, remove
        ? { method: 'DELETE' } : { method: 'POST', body: form });
      const payload = await response.json();
      if (!response.ok) throw new Error(payload.error ?? 'Portrait could not be changed.');
      onSaved(payload.character as Character);
      onClose();
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : 'Portrait could not be changed.');
    } finally {
      pending.current = false;
      setSaving(false);
    }
  }

  return (
    <Modal title="Change Profile Picture" onClose={() => { if (!pending.current) onClose(); }} footer={
      <div className="flex flex-wrap justify-end gap-2">
        {character.portraitRevision && <Button variant="danger" disabled={saving} onClick={() => void save(true)}>Remove portrait</Button>}
        <Button variant="secondary" disabled={saving} onClick={onClose}>Cancel</Button>
        <Button variant="primary" disabled={saving || !previewReady} onClick={() => void save()}>Save portrait</Button>
      </div>
    }>
      <div className="grid justify-items-center gap-4">
        {file && preview ? (
          // eslint-disable-next-line @next/next/no-img-element -- Preview of a local file before it is uploaded.
          <img key={preview} ref={previewImage} src={preview} alt="Portrait preview" className="h-36 w-36 rounded-full border border-[var(--brass)] object-cover"
            onLoad={() => setPreviewReady(true)} onError={() => { setPreviewReady(false); setError('This file could not be opened as an image.'); }} />
        ) : <CharacterAvatar character={character} className="h-36 w-36" />}
        <label className="grid w-full gap-2 text-sm font-bold">Portrait image
          <input className="field w-full" type="file" accept={PORTRAIT_IMAGE_TYPES.join(',')} disabled={saving} onChange={event => {
            const picked = event.target.files?.[0];
            setError('');
            setPreview('');
            setPreviewReady(false);
            setFile(null);
            if (!picked) return;
            if (picked.size > PORTRAIT_SOURCE_BYTES || !PORTRAIT_IMAGE_TYPES.some(type => type === picked.type)) {
              setError(`Choose a JPEG, PNG, or WebP no larger than ${PORTRAIT_SOURCE_MEGABYTES} MB.`);
              return;
            }
            setFile(picked);
            setPreview(URL.createObjectURL(picked));
          }} />
        </label>
        {error && <p role="alert" className="w-full text-sm text-[var(--red)]">{error}</p>}
      </div>
    </Modal>
  );
}
