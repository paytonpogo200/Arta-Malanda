import assert from 'node:assert/strict';
import { readFileSync,mkdirSync,writeFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { loadSource } from './test-support/load-project-source.mjs';

const {compareItemWorkbook,exportItemWorkbook,workbookRows}=loadSource('src/features/exploration/itemWorkbook.ts');
const {readPackage,encodePackage,loadSheets,elements,rowData,writeWorkbook}=loadSource('src/features/exploration/itemWorkbookPackage.ts');
const {getWeightedLootItems,getLootRollCount}=loadSource('src/features/exploration/data.ts');
const original=readFileSync(new URL('../src/features/exploration/loot-workbook-template.xlsx',import.meta.url));
const sql=[1,2].map(part=>readFileSync(new URL(`../supabase/RUN_THIS_IN_SUPABASE_PART_${part}.sql`,import.meta.url),'utf8'));

test('Workbook fidelity, approval, recovery and loot through the application SQL',async t=>{
  const db=new PGlite({extensions:{citext,pgcrypto}});
  t.after(()=>db.close());
  await db.exec("create role anon;create role authenticated;create schema extensions;create extension pgcrypto with schema extensions;set check_function_bodies=off");
  for (const part of sql) await db.exec(part);
  await db.exec("set check_function_bodies=on");
  await db.exec(`with actors as (
    insert into public.profiles(username,display_name,password_hash,role) values ('xlsx-dm','Workbook DM',repeat('d',30),'dm'),('xlsx-player','Player',repeat('p',30),'player') returning id,role
  ) insert into public.app_sessions(profile_id,token_hash)
  select id,encode(extensions.digest('xlsx-' || role::text,'sha256'),'hex') from actors`);
  const token='xlsx-dm';
  const rpc=async (query,args=[])=>{
    await db.exec('set role anon');
    try{return (await db.query(query,args)).rows[0]?.result;}
    finally{await db.exec('reset role');}
  };
  const state=()=>rpc('select public.get_item_workbook_state($1) result',[token]);
  const apply=(before,changes,kind='configuration',file=null,validate=false)=>rpc(
    'select public.apply_item_workbook($1,$2,$3::jsonb,$4,$5,$6,$7) result',
    [token,before.fingerprint,JSON.stringify(changes),'Test workbook.xlsx',file?.toString('base64')??null,kind,validate]);
  const first=await state();
  assert.equal(first.loot.length,165);
  await assert.rejects(rpc('select public.get_item_workbook_state($1) result',['xlsx-player']),/Dungeon Master/);
  await assert.rejects(rpc('select public.apply_item_workbook($1,$2,$3::jsonb,$4,$5,$6) result',
    ['xlsx-player',first.fingerprint,'[]','',null,'export']),/Dungeon Master/);
  await assert.rejects(rpc('select id result from public.item_workbook_versions'),/permission denied/);
  const legacy=await compareItemWorkbook(original,first);
  assert.deepEqual(legacy.errors,[]);
  assert.deepEqual(legacy.warnings,[]);
  assert.deepEqual(legacy.changes.filter(change=>change.loot).map(change=>[change.name,change.fields.filter(field=>field.label.startsWith('Loot: '))]),[],
    'An unedited source file must not alter any configured loot weights or rules.');
  const current=await exportItemWorkbook(first);
  const parts=await readPackage(current), view=loadSheets(parts);
  const oldParts=await readPackage(original);
  assert.deepEqual(view.sheets.map(sheet=>sheet.name),['Loot Table','Generator','Roll Helper','Settings','Item Details']);
  for(const path of ['xl/worksheets/sheet3.xml','xl/worksheets/sheet4.xml','xl/styles.xml','xl/sharedStrings.xml','xl/drawings/drawing1.xml']){
    assert.deepEqual(parts.get(path),oldParts.get(path),path);
  }
  const formulas=elements(view.sheets[1].doc,'f');
  assert.equal(formulas.filter(f=>f.textContent.includes('SWITCH(')).length,0);
  assert.match(formulas.find(f=>f.parentNode.getAttribute('r')==='D2').textContent,/IF\(\$B\$3="Large Cave",1.33,/);
  const exported=await compareItemWorkbook(current,first);
  assert.deepEqual(exported.errors,[]);
  assert.deepEqual(exported.warnings,[]);
  assert.deepEqual(exported.changes,[]);
  const sheetRows=workbookRows(first);
  const torch=sheetRows.loot.find(row=>row[0]==='Torch');
  torch[6]=117;
  const edited=await writeWorkbook(sheetRows.loot,sheetRows.details);
  const review=await compareItemWorkbook(edited,first);
  assert.deepEqual(review.errors,[]);
  assert.equal(review.changes.length,1);
  assert.equal(review.changes[0].name,'Torch');
  assert.deepEqual(review.changes[0].fields,[{label:'Loot: weight',before:100,after:117}]);
  const validation=await apply(first,review.changes,'import',null,true);
  assert.deepEqual(validation,{valid:true});
  assert.equal((await state()).fingerprint,first.fingerprint);
  const invalid=[...review.changes,{name:'Invalid',loot:{...review.changes[0].loot,weight:-1},lootId:review.changes[0].lootId}];
  await assert.rejects(apply(first,invalid,'import',edited),/Review loot quantities/);
  assert.equal((await state()).fingerprint,first.fingerprint);
  const receipt=await apply(first,review.changes,'import',edited);
  const next=await state();
  assert.equal(next.loot.find(row=>row.name==='Torch').weight,117);
  assert.deepEqual(next.catalog,first.catalog);
  assert.equal(next.history[0].actor,'Workbook DM');
  await assert.rejects(apply(first,review.changes,'import',edited),/Review the file again/);
  const stored=await rpc("select public.get_item_workbook_state($1,$2,'original') result",[token,receipt.id]);
  assert.deepEqual(Buffer.from(stored.data,'base64'),edited);
  const before=await rpc("select public.get_item_workbook_state($1,$2,'before') result",[token,receipt.id]);
  const restoreWorkbook=await exportItemWorkbook(before);
  const restoration=await compareItemWorkbook(restoreWorkbook,next);
  await apply(next,restoration.changes,'import',restoreWorkbook);
  assert.equal((await state()).loot.find(row=>row.name==='Torch').weight,100);
  const named=await state();
  const forgedRow={name:'Crimson Fixture',type:'weapon',rarity:'Ascendant',biomes:['Any'],minDifficulty:1,maxDifficulty:5,weight:0.125,
    minQuantity:1,maxQuantity:1,active:true,towerBaseOnly:false,stackable:false,ascendantApproved:true,notes:''};
  const crimson={name:'Crimson Fixture',patch:{name:'Crimson Fixture',type:'weapon',rarity:'Ascendant',stackable:false},loot:forgedRow};
  await assert.rejects(apply(named,[{...crimson,loot:{...forgedRow,ascendantApproved:false}}]),/Ascendant weight/);
  await apply(named,[crimson]);
  const configured=await state();
  const roll=configured.loot.find(row=>row.name===crimson.name);
  const weighted=getWeightedLootItems(configured.loot,configured.settings,'Any',1,'Base','Normal','Greatest');
  assert.equal(weighted.find(row=>row.item.id===roll.id).adjustedWeight,0.125);
  assert.ok(roll.catalogId);
  const character=(await db.query("insert into public.characters(name,inventory_slots) values ('Workbook Fixture',5) returning id")).rows[0].id;
  const awarded=await rpc('select public.award_exploration_loot_item($1,$2,$3,1) result',[token,character,roll.id]);
  assert.equal(awarded.catalogItemId,roll.catalogId);
  const characterInventory=(await db.query('select to_jsonb(i) item from public.inventory_items i where character_id=$1',[character])).rows;
  const nameChange={name:'Crimson Fixture Revised',catalogId:roll.catalogId,
    patch:{name:'Crimson Fixture Revised',expectedRevision:configured.catalog.find(item=>item.id===roll.catalogId).revision}};
  await apply(configured,[nameChange]);
  const renamed=await state();
  assert.equal(renamed.loot.find(row=>row.id===roll.id).name,nameChange.name);
  assert.deepEqual((await db.query('select to_jsonb(i) item from public.inventory_items i where character_id=$1',[character])).rows,characterInventory);
  await apply(renamed,[{name:nameChange.name,catalogId:roll.catalogId,lootId:roll.id,loot:{...forgedRow,name:nameChange.name,active:false}}]);
  const disabled=await state();
  const disabledWorkbook=workbookRows(disabled).loot.find(row=>row[17]===roll.id);
  assert.equal(disabledWorkbook[6],0);
  assert.equal(disabledWorkbook[19],0.125);
  assert.equal(disabled.catalog.find(item=>item.id===roll.catalogId).active,true);
  for (const part of sql) await db.exec(part);
  assert.equal((await state()).fingerprint,disabled.fingerprint);
  let comparisons=0;
  const visible=disabled.loot.filter(row=>row.active);
  const settings=first.settings;
  for(const biome of settings.biomes) for(const difficulty of settings.difficulties)
    for(const pool of settings.poolSizes) for(const room of settings.roomTypes) for(const luck of settings.luckPotionOptions){
      assert.deepEqual(getWeightedLootItems(visible,disabled.settings,biome,difficulty,pool,room,luck),
        getWeightedLootItems(first.loot.filter(row=>row.active),settings,biome,difficulty,pool,room,luck));
      assert.equal(getLootRollCount(disabled.settings,pool,room),getLootRollCount(settings,pool,room));
      comparisons++;
    }
  assert.equal(comparisons,3360);
  const extra=workbookRows(first);
  for (const row of extra.loot.slice(1)) row[6]=0;
  for(let i=0;i<100;i++) extra.loot.push([`Extra ${i}`,'tool','Any',1,5,'Rare',5,1,1,false,true,false,null,null,false,false,false]);
  for(const row of extra.loot.slice(-100,-1)) row[6]=0;
  const finalRow=extra.loot.at(-1);
  finalRow[1]='ore';finalRow[7]=0.5;finalRow[8]=0.5;finalRow[23]=0.5;
  const expanded=await writeWorkbook(extra.loot,extra.details);
  const xl=loadSheets(await readPackage(expanded));
  const rows=rowData(xl.sheets[0].doc,xl.strings,24,1000);
  assert.equal(rows.length,266);
  const last=elements(xl.sheets[2].doc,'f').find(f=>f.parentNode.getAttribute('r')==='N266');
  assert.equal(last.textContent,'IF(K266>0,A266,N265)');
  assert.ok(elements(xl.sheets[1].doc,'f').some(f=>f.textContent?.includes('$K$2:$K$266')));
  assert.deepEqual((await compareItemWorkbook(expanded,first)).errors,[]);
  const corrupted=await readPackage(current);
  corrupted.set('xl/worksheets/sheet2.xml',Buffer.from(corrupted.get('xl/worksheets/sheet2.xml').toString().replace('IF($B$3=','NO_SUCH_FORMULA($B$3=')));
  assert.match((await compareItemWorkbook(await encodePackage(corrupted),first)).warnings[0],/Generator.*formula/);
  await assert.rejects(readPackage(Buffer.from('not a workbook')),/valid/);
  await assert.rejects(readPackage(Buffer.alloc(1000000)),/900 KB/);
  const directory=new URL('../outputs/workbook-tests/',import.meta.url);
  mkdirSync(directory,{recursive:true});
  writeFileSync(new URL('standard-state.json',directory),JSON.stringify(first));
  writeFileSync(new URL('standard.xlsx',directory),current);
  writeFileSync(new URL('expanded.xlsx',directory),expanded);
});
