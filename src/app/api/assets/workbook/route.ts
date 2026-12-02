import { NextRequest, NextResponse } from 'next/server';
import { exaltedWeaponText } from '@/features/catalog/exaltedWeapon';
import { compareItemWorkbook, exportItemWorkbook, type WorkbookChange, type WorkbookState } from '@/features/exploration/itemWorkbook';
import { MAX_UPLOAD } from '@/features/exploration/itemWorkbookPackage';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export const runtime='nodejs';
const downloadType='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const headers={'Cache-Control':'private, no-store'};
const bad=(error:string,status=400)=>NextResponse.json({error:exaltedWeaponText(error)},{status,headers});

async function connect() {
  const token=await readSessionToken();
  if (!token) throw Object.assign(new Error('Log in to manage workbooks.'),{status:401});
  const db=createAuthDatabaseClient();
  if (!db) throw Object.assign(new Error('The campaign database is not connected.'),{status:503});
  return {token,db};
}
function fail(error:unknown) {
  const detail=error as {message?:string;status?:number;code?:string};
  return bad(detail.code==='PGRST202' ? 'Install the matching database update first.' : detail.message ?? 'Workbook operation failed.',
    detail.status ?? (detail.code==='42501'?403:detail.code==='28000'?401:detail.code==='40001'?409:detail.code==='PGRST202'?503:400));
}
const rpcArgs=(token:string,state:WorkbookState)=>({p_session_token:token,p_fingerprint:state.fingerprint});
const download=(bytes:Buffer,filename:string)=>new NextResponse(new Uint8Array(bytes),{headers:{...headers,
  'Content-Type':downloadType,'Content-Disposition':`attachment; filename="${filename.replace(/[^a-zA-Z0-9 ._-]/g,'_')}"`}});
async function boundedBody(request:NextRequest,limit:number) {
  const contentType=request.headers.get('content-type')??'';
  const reader=request.body?.getReader();
  const chunks:Uint8Array[]=[];
  let size=0;
  if (reader) try {
    for(;;) {
      const {done,value}=await reader.read();
      if(done) break;
      size+=value.byteLength;
      if(size>limit) {
        await reader.cancel();
        throw Object.assign(new Error('Workbook request exceeds its size limit.'),{status:413});
      }
      chunks.push(value);
    }
  } finally {reader.releaseLock();}
  return new Response(new Uint8Array(Buffer.concat(chunks)),{headers:{'Content-Type':contentType}});
}

export async function GET(request:NextRequest) {
  try {
    const {token,db}=await connect();
    const version=request.nextUrl.searchParams.get('version'), variant=request.nextUrl.searchParams.get('variant')??'approved';
    const exporting=request.nextUrl.searchParams.get('download')==='1';
    if (version && !exporting) return bad('Choose a workbook download.');
    const {data,error}=await db.rpc('get_item_workbook_state',{p_session_token:token,p_version:version,p_variant:variant});
    if (error) throw error;
    if (!exporting) return NextResponse.json(data,{headers});
    if (version && variant==='original') return download(Buffer.from(data.data,'base64'),data.filename);
    const bytes=await exportItemWorkbook(data as WorkbookState);
    const filename=version ? `Arta Malanda Items ${variant} ${version.slice(0,8)}.xlsx`:'Arta Malanda Item Workbook.xlsx';
    if (!version) {
      const receipt=await db.rpc('apply_item_workbook',{...rpcArgs(token,data),p_changes:[],p_kind:'export',p_filename:filename,p_original:null});
      if (receipt.error) throw receipt.error;
    }
    return download(bytes,filename);
  } catch(error) {return fail(error);}
}

export async function POST(request:NextRequest) {
  try {
    const {token,db}=await connect();
    const {data,error}=await db.rpc('get_item_workbook_state',{p_session_token:token});
    if (error) throw error;
    const state=data as WorkbookState;
    const args=rpcArgs(token,state);
    const stage=request.nextUrl.searchParams.get('stage');
    const contentLength=Number(request.headers.get('content-length'));
    if (contentLength>MAX_UPLOAD+100000) return bad('Choose an .xlsx file under 900 KB.',413);
    if (stage==='configuration') {
      const body=await (await boundedBody(request,32000)).json();
      if (body.fingerprint!==state.fingerprint) return bad('The catalog or loot changed. Reload before saving.',409);
      const current=state.loot.find(row=>row.id===body.lootId);
      const catalog=state.catalog.find(row=>row.id===(current?.catalogId??body.catalogId));
      if (!current && !catalog) return bad('Choose a catalog item.');
      const identity=current??catalog!;
      const loot={...body.loot,name:identity.name,type:identity.type,rarity:identity.rarity,stackable:identity.stackable};
      if (!current && loot.active!==true) return bad('Enable eligibility to create a loot configuration.');
      const {data:receipt,error:saveError}=await db.rpc('apply_item_workbook',{...args,p_kind:'configuration',p_filename:'Loot settings',p_original:null,
        p_changes:[{name:identity.name,catalogId:catalog?.id,lootId:current?.id,loot}]});
      if (saveError) throw saveError;
      return NextResponse.json(receipt,{headers});
    }
    if (stage!=='review' && stage!=='confirm') return bad('Choose review or confirmation.');
    const form=await (await boundedBody(request,MAX_UPLOAD+100000)).formData();
    const file=form.get('file');
    if (!(file instanceof File) || !/\.xlsx$/i.test(file.name) || file.size>MAX_UPLOAD) return bad('Choose an .xlsx file under 900 KB.',413);
    const bytes=Buffer.from(await file.arrayBuffer());
    const review=await compareItemWorkbook(bytes,state);
    const filename=file.name.replace(/[^a-zA-Z0-9 ._-]/g,'_').slice(-150);
    if (stage==='review') {
      if (!review.errors.length) {
        const validated=await db.rpc('apply_item_workbook',{...args,
          p_changes:review.changes.filter(change=>change.kind!=='missing'),p_kind:'import',p_original:null,p_filename:filename,p_validate:true});
        if (validated.error?.code==='40001') throw validated.error;
        if (validated.error) review.errors.push(exaltedWeaponText(validated.error.message));
      }
      return NextResponse.json(review,{headers});
    }
    if (review.errors.length) return bad(review.errors[0]);
    if (form.get('fingerprint')!==state.fingerprint) return bad('The catalog or loot changed. Review the file again.',409);
    if (review.warnings.length && form.get('keepTrusted')!=='true') return bad('Confirm that the approved Generator formulas and Settings will be retained.');
    const choices=JSON.parse(String(form.get('choices')??'{}')) as Record<string,string>;
    const changes:(WorkbookChange & {action?:string})[]=review.changes.flatMap(change=>{
      const choice=choices[change.key];
      if (change.kind!=='missing') return choice==='skip' ? []:[change];
      if (choice==='archive' || (choice==='remove' && change.catalogId)) return [{...change,action:choice}];
      return [];
    });
    const {data:receipt,error:applyError}=await db.rpc('apply_item_workbook',{...args,p_kind:'import',p_filename:filename,p_original:bytes.toString('base64'),p_changes:changes});
    if (applyError) throw applyError;
    return NextResponse.json(receipt,{headers});
  } catch(error) {return fail(error);}
}
