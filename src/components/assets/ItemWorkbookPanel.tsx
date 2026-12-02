'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { Download, FileSpreadsheet, History, Settings2, Upload } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Modal } from '@/components/ui/Modal';
import { SelectField, TextField } from '@/components/ui/Field';
import { itemDisplayName } from '@/features/catalog/exaltedWeapon';
import { matchesCatalogNameSearch } from '@/features/catalog/search';
import type { DocumentRow, WorkbookChange, WorkbookReview, WorkbookState } from '@/features/exploration/itemWorkbook';

const endpoint='/api/assets/workbook';
const empty={fingerprint:'',catalog:[],loot:[],conversions:[],biomes:[],difficulties:[]} satisfies WorkbookState;
const printable=(value:DocumentRow[string])=>value===null || value===''?'—':typeof value==='object'?JSON.stringify(value,null,2):String(value);
const kinds={new:'New',modified:'Modified',missing:'Missing'};

export function ItemWorkbookPanel({onApplied}:{onApplied:()=>void}) {
  const [state,setState]=useState<WorkbookState>(empty);
  const [review,setReview]=useState<WorkbookReview|null>(null);
  const [file,setFile]=useState<File|null>(null);
  const [choices,setChoices]=useState<Record<string,string>>({});
  const [tab,setTab]=useState<WorkbookChange['kind']>('modified');
  const [trust,setTrust]=useState(false);
  const [panel,setPanel]=useState<'instructions'|'review'|'confirm'|'history'|'loot'|null>(null);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState('');
  const [notice,setNotice]=useState('');
  const fileInput=useRef<HTMLInputElement>(null);
  const pending=useRef(false);
  const refresh=useCallback(async()=>{
    const response=await fetch(endpoint,{cache:'no-store'});
    const value=await response.json();
    if (!response.ok) throw new Error(value.error);
    setState(value);
  },[]);
  useEffect(()=>{void refresh().catch(cause=>setError(cause.message));},[refresh]);
  async function run(task:()=>Promise<void>) {
    if (pending.current) return;
    pending.current=true;setBusy(true);setError('');setNotice('');
    try {await task();}
    catch(cause){setError(cause instanceof Error?cause.message:'Workbook operation failed.');}
    finally{pending.current=false;setBusy(false);}
  }
  function requestReview(selected:File) {
    void run(async()=>{
      const body=new FormData();body.append('file',selected);
      setReview(null);setFile(selected);setChoices({});setTrust(false);setPanel('review');
      const response=await fetch(endpoint+'?stage=review',{method:'POST',body});
      const value:WorkbookReview & {error?:string}=await response.json();
      if (!response.ok) throw new Error(value.error);
      setReview(value);setTab(value.changes.some(change=>change.kind==='modified')?'modified':value.changes.some(change=>change.kind==='new')?'new':'missing');
    });
  }
  function confirm() {
    if (!file || !review) return;
    void run(async()=>{
      const body=new FormData();body.append('file',file);body.append('fingerprint',review.fingerprint);
      body.append('choices',JSON.stringify(choices));body.append('keepTrusted',String(trust));
      const response=await fetch(endpoint+'?stage=confirm',{method:'POST',body});
      const value=await response.json();
      if (!response.ok) throw new Error(value.error);
      setPanel(null);setReview(null);setFile(null);
      setNotice(`Import approved. ${value.summary.entries} changes applied.`);
      onApplied();await refresh();
    });
  }
  function download(version?:string,variant='approved') {
    void run(async()=>{
      const query=new URLSearchParams({download:'1',...(version?{version,variant}:{})});
      const response=await fetch(endpoint+'?'+query);
      if (!response.ok) throw new Error((await response.json()).error);
      const url=URL.createObjectURL(await response.blob());
      const link=document.createElement('a');link.href=url;
      link.download=response.headers.get('content-disposition')?.match(/filename="([^"]+)"/)?.[1]??'Item Workbook.xlsx';
      link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
      if (!version) {setNotice('Workbook exported.');await refresh();}
    });
  }
  const errorLine=error && <p role="alert" className="break-words text-sm text-[var(--red)]">{error}</p>;
  const changes=review?.changes??[];
  const selected=changes.filter(change=>change.kind!=='missing'&&choices[change.key]!=='skip');
  const retired=changes.filter(change=>change.kind==='missing'&&['archive','remove'].includes(choices[change.key]??''));
  const kept=(review?.unchanged??0)+changes.filter(change=>change.kind==='missing'&&!['archive','remove'].includes(choices[change.key]??'')||(change.kind==='modified'&&choices[change.key]==='skip')).length;
  return <>
    <Card>
      <div className="rule-title mb-3"><h3 className="text-sm font-black uppercase">Spreadsheet Management</h3></div>
      <div className="flex flex-wrap gap-2">
        <Button disabled={busy} variant="primary" type="button" onClick={()=>{setError('');setPanel('instructions');}}><Upload className="mr-2 inline" size={16}/>Import Workbook</Button>
        <input ref={fileInput} type="file" hidden accept=".xlsx" aria-label="Item workbook file" onChange={event=>{
          const selected=event.target.files?.[0];event.target.value='';if(selected) requestReview(selected);
        }}/>
        <Button disabled={busy} type="button" onClick={()=>download()}><Download className="mr-2 inline" size={16}/>Export Current Workbook</Button>
        {review&&file&&<Button disabled={busy} type="button" onClick={()=>{setError('');setPanel('review');}}>Resume Import Review</Button>}
        <Button disabled={busy} type="button" onClick={()=>{setPanel('history');void run(refresh);}}><History className="mr-2 inline" size={16}/>Import History</Button>
        <Button disabled={busy || !state.fingerprint} type="button" onClick={()=>{setError('');setPanel('loot');}}><Settings2 className="mr-2 inline" size={16}/>Loot Configuration</Button>
      </div>
      {!panel && errorLine}
      {notice && <p role="status" className="mt-2 text-sm">{notice}</p>}
    </Card>
    {panel==='instructions' && <Modal title="Import Workbook" onClose={()=>setPanel(null)} footer={<div className="flex flex-wrap justify-between gap-2">
      <Button type="button" disabled={busy} onClick={()=>download()}>Export Current Workbook</Button>
      <Button type="button" variant="primary" disabled={busy} onClick={()=>fileInput.current?.click()}>Choose .xlsx File</Button>
    </div>}>
      <div className="grid gap-3 text-sm">
        {errorLine}
        <p>Keep a copy of the current workbook before making substantial edits.</p>
        <p>The upload compares new, changed, missing, and unchanged catalog and loot entries and checks the Generator formulas and settings. Nothing changes until you confirm.</p>
        <p>Player ownership, equipment, and individual enhancements stay intact. Approved shared properties update linked copies; unchanged definitions aren’t rewritten.</p>
        <p>Missing items are kept by default. You can archive them or request removal where it’s safe. New items stay out of random loot unless you explicitly enable it.</p>
      </div>
    </Modal>}
    {panel==='review' && <Modal size="wide" title="Import Review" onClose={()=>{if(!pending.current)setPanel(null);}}
      footer={<div className="flex flex-wrap items-center justify-end gap-2">
        <Button disabled={busy} type="button" onClick={()=>setPanel(null)}>Cancel</Button>
        <Button variant="primary" disabled={busy||!review||!!review.errors.length||!!review.warnings.length&&!trust} type="button" onClick={()=>setPanel('confirm')}>Review Summary</Button>
      </div>}>
      <div className="grid min-w-0 gap-3">
        <p className="flex items-center gap-2 break-all"><FileSpreadsheet size={18} className="shrink-0"/>{file?.name}</p>
        {busy&&!review&&<p role="status">Validating workbook…</p>}
        {errorLine}
        {review && <>
          {review.errors.length>0 && <section className="rounded-lg border border-[var(--red)]/50 p-3"><h4 className="font-bold">Invalid data</h4><ul className="list-disc pl-5 text-sm">{review.errors.map((issue,i)=><li key={i}>{issue}</li>)}</ul></section>}
          {review.warnings.length>0 && <section className="rounded-lg border border-[var(--line)] p-3"><h4 className="font-bold">Generator and Workbook Changes</h4>
            <ul className="list-disc pl-5 text-sm">{review.warnings.map(warning=><li key={warning}>{warning}</li>)}</ul>
            <label className="mt-2 flex gap-2 text-sm"><input type="checkbox" checked={trust} onChange={event=>setTrust(event.target.checked)}/>Keep the approved Generator formulas, dropdowns, and Settings</label>
          </section>}
          <div className="flex flex-wrap items-center gap-2" aria-label="Import changes">
            {Object.entries(kinds).map(([value,label])=><Button key={value} type="button" className="px-3 py-2 text-sm"
              aria-pressed={tab===value} variant={tab===value?'primary':'secondary'} onClick={()=>setTab(value as WorkbookChange['kind'])}>{label} ({review.changes.filter(change=>change.kind===value).length})</Button>)}
            <span className="text-sm text-[var(--muted)]">{review.unchanged} unchanged</span>
          </div>
          <div className="grid gap-2">
            {review.changes.filter(change=>change.kind===tab).map(change=><details key={change.key} className="min-w-0 rounded-lg border border-[var(--line)] p-3">
              <summary className="cursor-pointer break-words font-bold">{change.name}{change.kind==='missing'&&!change.catalogId?' (loot)':''}</summary>
              {change.kind==='missing' ? <label className="mt-2 block text-sm">Missing item
                <SelectField value={choices[change.key]??'keep'} onChange={event=>setChoices({...choices,[change.key]:event.target.value})}>
                  <option value="keep">Keep existing</option><option value="archive">{change.catalogId?'Archive item':'Disable loot'}</option>
                  {change.catalogId&&<option value="remove">Remove only if unreferenced</option>}
                </SelectField></label> : <>
                <label className="mt-2 flex gap-2 text-sm"><input type="checkbox" checked={choices[change.key]!=='skip'}
                  onChange={event=>setChoices({...choices,[change.key]:event.target.checked?'apply':'skip'})}/>Apply this change</label>
                <dl className="mt-2 grid gap-2 text-sm">
                  {change.fields.map((field,index)=><div key={index} className="grid grid-cols-2 gap-2 border-t border-[var(--line)] pt-2">
                    <dt className="col-span-2 font-bold">{field.label}</dt>
                    <dd className="min-w-0 whitespace-pre-wrap break-words"><span className="block text-xs text-[var(--muted)]">Current</span>{printable(field.before)}</dd>
                    <dd className="min-w-0 whitespace-pre-wrap break-words"><span className="block text-xs text-[var(--muted)]">Proposed</span>{printable(field.after)}</dd>
                  </div>)}
                </dl>
              </>}
            </details>)}
          </div>
        </>}
      </div>
    </Modal>}
    {panel==='confirm' && <Modal title="Confirm Import" onClose={()=>{if(!busy)setPanel('review');}} footer={<div className="flex flex-wrap justify-end gap-2">
      <Button type="button" disabled={busy} onClick={()=>setPanel('review')}>Back to Review</Button>
      <Button type="button" variant="primary" disabled={busy||!review||!!review.errors.length||!!review.warnings.length&&!trust} onClick={confirm}>Confirm Import</Button>
    </div>}>
      {errorLine}
      <dl className="mt-2 grid grid-cols-[1fr_auto] gap-x-4 gap-y-2 text-sm">
        <dt>Items to add</dt><dd>{selected.filter(change=>change.kind==='new').length}</dd>
        <dt>Items to modify</dt><dd>{selected.filter(change=>change.kind==='modified').length}</dd>
        <dt>Items to archive or remove</dt><dd>{retired.length}</dd>
        <dt>Existing items to retain unchanged</dt><dd>{kept}</dd>
        <dt>Loot entries to update or disable</dt><dd>{selected.filter(change=>change.loot).length+retired.filter(change=>change.lootId).length}</dd>
        <dt>Generator formula and setting changes to apply</dt><dd>0</dd>
      </dl>
      {!!review?.warnings.length && <p className="mt-3 text-sm text-[var(--muted)]">The approved Generator formulas and settings will be retained.</p>}
    </Modal>}
    {panel==='history' && <Modal size="wide" title="Workbook History" onClose={()=>setPanel(null)}>
      <div className="grid min-w-0 gap-3">
        {errorLine}
        <p className="text-sm text-[var(--muted)]">To recover an earlier version, download its before-import workbook and review it as a new import.</p>
        {(state.history??[]).map(entry=><article key={entry.id} className="grid gap-2 rounded-lg border border-[var(--line)] p-3">
          <div><h4 className="break-words font-bold">{entry.filename}</h4><p className="text-sm text-[var(--muted)]">{entry.kind} · {entry.actor} · {new Date(entry.createdAt).toLocaleString()} · {entry.id.slice(0,8)}</p></div>
          <div className="flex flex-wrap gap-2">
            {entry.kind==='import'&&<Button type="button" disabled={busy} onClick={()=>download(entry.id,'original')}>Original upload</Button>}
            {entry.kind!=='export'&&<Button type="button" disabled={busy} onClick={()=>download(entry.id,'before')}>Before update</Button>}
            <Button type="button" disabled={busy} onClick={()=>download(entry.id)}>Approved workbook</Button>
          </div>
        </article>)}
        {!state.history?.length && <p>No workbook versions yet.</p>}
      </div>
    </Modal>}
    {panel==='loot' && <LootConfiguration state={state} busy={busy} error={errorLine} close={()=>setPanel(null)} save={(id,lootId,loot)=>void run(async()=>{
      const response=await fetch(endpoint+'?stage=configuration',{method:'POST',headers:{'Content-Type':'application/json'},
        body:JSON.stringify({fingerprint:state.fingerprint,catalogId:id,lootId,loot})});
      const value=await response.json();if(!response.ok)throw new Error(value.error);
      await refresh();setPanel(null);setNotice('Loot configuration saved.');onApplied();
    })}/>}
  </>;
}

function LootConfiguration({state,error,close,save,busy}:{state:WorkbookState;error:React.ReactNode;close:()=>void;busy:boolean;save:(id:string,lootId:string|undefined,loot:DocumentRow)=>void}) {
  const [query,setQuery]=useState(''),[selected,setSelected]=useState(''),[draft,setDraft]=useState<DocumentRow>({});
  const entry=state.catalog.find(item=>item.id===selected);
  const configured=state.loot.find(item=>item.catalogId===selected || (!item.catalogId&&item.name===entry?.name));
  const results=[...state.catalog].sort((a,b)=>String(a.name).localeCompare(String(b.name)))
    .filter(item=>matchesCatalogNameSearch({name:String(item.name),key:String(item.key ?? '')},query));
  const update=(key:string,value:DocumentRow[string])=>setDraft(current=>({...current,[key]:value}));
  const number=(key:string,label:string,step='1')=><label className="min-w-0">{label}<TextField type="number" step={step} value={String(draft[key]??'')} onChange={event=>update(key,event.target.value===''?null:Number(event.target.value))}/></label>;
  return <Modal title="Loot Configuration" onClose={close} footer={<div className="flex justify-end gap-2">
    <Button type="button" disabled={busy} onClick={close}>Cancel</Button>
    <Button variant="primary" type="button" disabled={busy||!entry||(!configured&&!draft.active)} onClick={()=>save(selected,configured?String(configured.id):undefined,draft)}>Save Loot Settings</Button>
  </div>}>
    <div className="grid min-w-0 gap-3">
      {error}
      <label>Search catalog<TextField value={query} onChange={event=>setQuery(event.target.value)}/></label>
      <label>Catalog item<SelectField value={selected} onChange={event=>{
        const id=event.target.value;
        const picked=state.catalog.find(item=>item.id===id);
        const old=state.loot.find(item=>item.catalogId===id||(!item.catalogId&&item.name===picked?.name));
        setSelected(id);setDraft(old??{active:false,ascendantApproved:false,biomes:['Any'],minDifficulty:1,maxDifficulty:5,minQuantity:1,maxQuantity:1,weight:0,towerBaseOnly:false,notes:''});
      }}>
        <option value="">Choose item</option>{results.map(item=><option key={String(item.id)} value={String(item.id)}>{itemDisplayName({name:String(item.name)})} · {String(item.rarity)}</option>)}
      </SelectField></label>
      {entry && <>
        <label className="flex items-center gap-2 font-bold"><input type="checkbox" checked={Boolean(draft.active)} onChange={event=>update('active',event.target.checked)}/>Eligible for Random Loot</label>
        {!entry.active&&<p className="text-sm text-[var(--muted)]">Archived catalog item</p>}
        {entry.rarity==='Ascendant'&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={Boolean(draft.ascendantApproved)} onChange={event=>update('ascendantApproved',event.target.checked)}/>Approve this independent Ascendant weight</label>}
        <fieldset className="grid grid-cols-2 gap-2 rounded-lg border border-[var(--line)] p-2"><legend className="px-1 font-bold">Biomes</legend>
          {state.biomes.map(biome=><label className="flex gap-2" key={biome}><input type="checkbox" checked={(draft.biomes as string[]).includes(biome)}
            onChange={event=>update('biomes',event.target.checked?[...(draft.biomes as string[]),biome]:(draft.biomes as string[]).filter(value=>value!==biome))}/>{biome}</label>)}
        </fieldset>
        <div className="grid grid-cols-2 gap-2">
          {number('minDifficulty','Minimum difficulty')}{number('maxDifficulty','Maximum difficulty')}
          {number('minQuantity','Minimum quantity','0.5')}{number('maxQuantity','Maximum quantity','0.5')}
          {number('weight','Loot weight','any')}
        </div>
        <label className="flex gap-2"><input type="checkbox" checked={Boolean(draft.towerBaseOnly)} onChange={event=>update('towerBaseOnly',event.target.checked)}/>Tower and Base Only</label>
      </>}
    </div>
  </Modal>;
}
