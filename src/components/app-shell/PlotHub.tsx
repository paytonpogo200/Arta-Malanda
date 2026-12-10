'use client';

import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { Check, ImagePlus, Pencil, Plus, ScrollText, Trash2 } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { SelectField, TextAreaField, TextField } from '@/components/ui/Field';
import { Modal } from '@/components/ui/Modal';
import { campaignJson, requestCampaignTool } from '@/features/campaign-tools/client';
import { useLiveRefresh } from '@/hooks/useLiveRefresh';

type ImageKind = 'icon' | 'portrait';
type Objective = {
  id: string; title: string; description: string; classification: 'main' | 'side'; completed: boolean; order: number;
};
type Plot = { objectives: Objective[]; images: Partial<Record<ImageKind, string>> };
const sections = [['main', 'Main Story'], ['side', 'Side Plot']] as const;
const artwork = [['icon', 'Floating button image'], ['portrait', 'NPC portrait']] as const;
const emptyPlot: Plot = { objectives: [], images: {} };
const imageSource = (kind: ImageKind, revision: string) => `/api/plot/images/${kind}?v=${encodeURIComponent(revision)}`;

function PlotImage({ kind, revision, className }: { kind: ImageKind; revision: string; className: string }) {
  // eslint-disable-next-line @next/next/no-img-element -- Versioned private artwork is optimized at upload.
  return <img src={imageSource(kind, revision)} alt={kind === 'portrait' ? 'Portrait of The Plot' : ''} className={className} />;
}

export function PlotHub({ isDm }: { isDm: boolean }) {
  const [plot, setPlot] = useState<Plot>(emptyPlot);
  const [open, setOpen] = useState(false);
  const [showCompleted, setShowCompleted] = useState(false);
  const [settings, setSettings] = useState(false);
  const [draft, setDraft] = useState<Objective | null>(null);
  const [removing, setRemoving] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const sequence = useRef(0);
  const pending = useRef(false);

  const refresh = useCallback(async () => {
    if (pending.current) return;
    const generation = ++sequence.current;
    try {
      const data = await requestCampaignTool<Plot>('/api/plot');
      if (generation === sequence.current) { setPlot(data); setError(''); }
    } catch (cause) {
      if (generation === sequence.current) setError((cause as Error).message);
    }
  }, []);
  useEffect(() => { void refresh(); }, [refresh]);
  useLiveRefresh(['plot'], refresh);

  async function mutate(path: string, init: RequestInit) {
    if (pending.current) return false;
    pending.current = true;
    sequence.current += 1;
    setBusy(true);
    setError('');
    try {
      setPlot(await requestCampaignTool<Plot>(path, init));
      return true;
    } catch (cause) {
      setError((cause as Error).message);
      return false;
    } finally {
      pending.current = false;
      setBusy(false);
    }
  }

  function newObjective() {
    const order = Math.min(10000, Math.max(0, ...plot.objectives.filter(item => item.classification === 'main').map(item => item.order)) + 10);
    setDraft({ id: '', title: '', description: '', classification: 'main', completed: false, order });
  }

  async function saveObjective(event: FormEvent) {
    event.preventDefault();
    if (draft && await mutate('/api/plot', campaignJson({ id: draft.id || null, details: draft }))) setDraft(null);
  }

  function changeImage(kind: ImageKind, image?: File) {
    if (!image) return;
    const body = new FormData();
    body.set('image', image);
    void mutate(`/api/plot/images/${kind}`, { method: 'POST', body });
  }

  function close() {
    if (pending.current) return;
    setOpen(false); setSettings(false); setDraft(null); setRemoving(null);
  }

  return <>
    <button type="button" title="The Plot" aria-label="The Plot"
      className="fixed bottom-[var(--bottom-nav-space)] left-3 z-40 grid h-12 w-12 place-items-center overflow-hidden rounded-full border border-[var(--brass)] bg-[#242019] text-[var(--brass)] shadow-lg hover:bg-[#362b20] focus-visible:outline focus-visible:outline-offset-2 focus-visible:outline-[var(--brass)] sm:left-5 sm:h-14 sm:w-14"
      onClick={() => { setOpen(true); void refresh(); }}>
      {plot.images.icon ? <PlotImage kind="icon" revision={plot.images.icon} className="h-full w-full object-contain" /> : <ScrollText size={23} />}
    </button>
    {open && <Modal size="wide" title="The Plot" onClose={close}>
      <div className="grid min-w-0 gap-5 sm:grid-cols-[minmax(0,0.75fr)_minmax(0,1.6fr)]">
        <div className="relative grid h-32 place-items-center overflow-hidden rounded-lg border border-[var(--line)] bg-[#201d17] text-[var(--brass)]/75 sm:sticky sm:top-0 sm:h-[min(24rem,50dvh)]">
          {plot.images.portrait ? <PlotImage kind="portrait" revision={plot.images.portrait} className="absolute inset-0 h-full w-full object-contain p-2" /> : <ScrollText size={44} />}
        </div>
        <div className="grid min-w-0 content-start gap-5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={showCompleted} onChange={event => setShowCompleted(event.target.checked)} /> Show completed</label>
            {isDm && <div className="flex flex-wrap gap-2">
              <Button type="button" disabled={busy} variant="secondary" aria-expanded={settings} onClick={() => setSettings(value => !value)}><ImagePlus className="mr-1 inline" size={16} /> Artwork</Button>
              <Button type="button" disabled={busy} variant="primary" onClick={newObjective}><Plus className="mr-1 inline" size={16} /> Objective</Button>
            </div>}
          </div>
          {error && <p role="alert" className="break-words text-sm text-[var(--red)]">{error}</p>}
          {isDm && settings && <section aria-label="Plot artwork" className="grid gap-3 border-y border-[var(--line)] py-3">
            {artwork.map(([kind, label]) => <div key={kind} className="grid min-w-0 gap-2 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
              <label className="grid min-w-0 gap-1 text-sm font-bold">{label}
                <input className="field min-w-0" type="file" accept="image/png,image/jpeg,image/webp" disabled={busy} onChange={event => {
                  changeImage(kind, event.target.files?.[0]); event.target.value = '';
                }} />
              </label>
              {plot.images[kind] && <Button type="button" variant="ghost" disabled={busy} aria-label={`Remove ${label.toLowerCase()}`}
                title={`Remove ${label.toLowerCase()}`} onClick={() => void mutate(`/api/plot/images/${kind}`, { method: 'DELETE' })}><Trash2 size={16} /></Button>}
            </div>)}
          </section>}
          {isDm && draft && <form onSubmit={saveObjective} className="grid min-w-0 gap-3 rounded-lg border border-[var(--line)] p-3">
            <h4 className="font-black">{draft.id ? 'Edit objective' : 'New objective'}</h4>
            <label className="grid gap-1 text-sm">Title<TextField required maxLength={120} value={draft.title} onChange={event => setDraft({ ...draft, title: event.target.value })} /></label>
            <label className="grid gap-1 text-sm">Description<TextAreaField rows={3} maxLength={2500} value={draft.description} onChange={event => setDraft({ ...draft, description: event.target.value })} /></label>
            <div className="grid min-w-0 grid-cols-2 gap-2">
              <label className="grid min-w-0 gap-1 text-sm">Classification<SelectField value={draft.classification} onChange={event => setDraft({ ...draft, classification: event.target.value === 'side' ? 'side' : 'main' })}>
                {sections.map(([key, name]) => <option key={key} value={key}>{name}</option>)}</SelectField></label>
              <label className="grid min-w-0 gap-1 text-sm">Display order<TextField type="number" required min={0} max={10000} value={draft.order} onChange={event => setDraft({ ...draft, order: Number(event.target.value) })} /></label>
            </div>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.completed} onChange={event => setDraft({ ...draft, completed: event.target.checked })} /> Completed</label>
            <div className="flex flex-wrap justify-end gap-2"><Button type="button" disabled={busy} onClick={() => setDraft(null)}>Cancel</Button><Button type="submit" variant="primary" disabled={busy}>Save objective</Button></div>
          </form>}
          {sections.map(([key, name]) => {
            const entries = plot.objectives.filter(item => item.classification === key && (showCompleted || !item.completed));
            return <section key={key} aria-label={name}>
              <h4 className={`mb-2 border-b border-[var(--line)] pb-2 text-lg font-black ${key === 'main' ? 'text-[var(--brass)]' : 'text-[var(--paper)]'}`}>{name}</h4>
              {entries.length ? <ul className="divide-y divide-[var(--line)]">{entries.map(item => <li key={item.id} className="grid gap-2 py-3">
                <div className="flex min-w-0 items-start gap-2">
                  <strong className="min-w-0 flex-1 [overflow-wrap:anywhere]">{item.title}</strong>
                  {item.completed && <span className="flex shrink-0 items-center gap-1 text-xs font-bold text-[var(--teal)]"><Check size={14} /> Completed</span>}
                  {isDm && <div className="flex shrink-0 gap-1">
                    <Button type="button" variant="ghost" disabled={busy} className="p-2" title="Edit objective" aria-label={`Edit ${item.title}`} onClick={() => setDraft({ ...item })}><Pencil size={15} /></Button>
                    <Button type="button" variant="ghost" disabled={busy} className="p-2" title="Remove objective" aria-label={`Remove ${item.title}`} onClick={() => setRemoving(item.id)}><Trash2 size={15} /></Button>
                  </div>}
                </div>
                {item.description && <p className="whitespace-pre-wrap text-sm leading-relaxed text-[var(--muted)] [overflow-wrap:anywhere]">{item.description}</p>}
                {isDm && removing === item.id && <div className="flex flex-wrap gap-2">
                  <Button type="button" disabled={busy} onClick={() => setRemoving(null)}>Keep objective</Button>
                  <Button type="button" variant="danger" disabled={busy} onClick={async () => {
                    if (await mutate('/api/plot', campaignJson({ id: item.id, details: null }))) {
                      setRemoving(null); if (draft?.id === item.id) setDraft(null);
                    }
                  }}>Remove objective</Button>
                </div>}
              </li>)}</ul> : <p className="py-2 text-sm text-[var(--muted)]">No {showCompleted ? '' : 'active '}objectives.</p>}
            </section>;
          })}
        </div>
      </div>
    </Modal>}
  </>;
}
