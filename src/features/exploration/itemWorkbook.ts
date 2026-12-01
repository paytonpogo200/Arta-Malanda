import { ITEM_TYPES } from '@/features/inventory/data';
import { rarityOptions } from '@/lib/utils/rarity';
import { categoryToItemType, parseLootWorkbook } from './workbook';
import { loadSheets, readPackage, rowData, templateBytes, templatePackage, TOOL_CAPACITY, workbookDifferences, writeWorkbook, type CellValue } from './itemWorkbookPackage';

type Json=string|number|boolean|null|Json[]|{[key:string]:Json};
export type DocumentRow=Record<string,Json>;
export type WorkbookState={
  fingerprint:string;
  catalog:DocumentRow[];
  loot:DocumentRow[];
  conversions:DocumentRow[];
  settings?:DocumentRow;
  biomes:string[];
  difficulties:number[];
  history?:{id:string;createdAt:string;actor:string;kind:string;filename:string;summary:DocumentRow}[];
};
export type WorkbookChange={
  key:string; name:string; kind:'new'|'modified'|'missing';
  fields:{label:string;before:Json;after:Json}[];
  catalogId?:string; lootId?:string; patch?:DocumentRow; conversion?:DocumentRow; loot?:DocumentRow;
};
export type WorkbookReview={fingerprint:string; changes:WorkbookChange[]; warnings:string[]; errors:string[]; unchanged:number; legacy:boolean};

const BASE_HEADERS=['Item','Type','Biomes','Min Difficulty','Max Difficulty','Rarity','Loot Pool Weight','Min Qty','Max Qty','Tower and Base Only','Stackable','Convertible','Convert Material','Convert Scale Number','Can be crafted into Dragonscale Scales','Can Be Enhanced','Can Be Enchanted'];
const LOOT_HEADERS=[...BASE_HEADERS,'Loot ID','Eligible for Random Loot','Configured Weight','Confirm Ascendant Weight','Catalog ID','Loot Notes','Roll Quantity Step'];
const DETAIL_FIELDS=['id','name','type','rarity','category','notes','material','quantityStep','stackable','isTwoHanded','storageCapacity','visualIcon','active','order','canBeEnhanced','canBeEnchanted','properties','defaultModifiers','convertible','convertScaleItem','convertScaleNumber','dragonFragment'] as const;
const DETAILS=['Catalog ID','Item','Type','Rarity','Category','Description','Material','Quantity Step','Stackable','Two-Handed','Storage Slots','Icon','Catalog Active','Display Order','Can Be Enhanced','Can Be Enchanted','Properties (JSON list)','Effects, Abilities and Forge Defaults (JSON)','Convertible','Convert Material','Convert Scale Number','Dragonscale Fragment'];
const UUID=/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i;
const LEGACY_NAMES:Record<string,string>={'mountian rune':'Mountain Rune','fine clothe':'Fine Cloth','cooking pots':'Cooking Pots','ink and paper':'Ink and Paper','standard hammer':'Standard Hammer','standard axe':'Standard Axe','winter wear':'Winter Wear','heat wear':'Heat Wear','rainproof wear':'Rainproof Wear','basic meal':'Basic Meal','tavern meal':'Tavern Meal','fine inn':'Fine Inn'};
const nameKey=(value:unknown)=>String(value ?? '').trim().toLowerCase();
const present=(value:CellValue|undefined)=>value!==null && value!==undefined && value!=='';
const str=(value:unknown)=>String(value ?? '');
const keyOf=(entry:DocumentRow)=>str(entry.id);
const same=(a:Json|undefined,b:Json|undefined)=>canonical(a??null)===canonical(b??null);
function canonical(val:Json):string {
  if (Array.isArray(val)) return '['+val.map(canonical).join(',')+']';
  if (val!==null && typeof val==='object') return '{'+Object.keys(val).sort().map(key=>JSON.stringify(key)+':'+canonical(val[key])).join(',')+'}';
  return JSON.stringify(val);
}
function word(value:CellValue|undefined,max:number,label:string,mandatory=false,keepWhitespace=false) {
  if (!present(value) && !mandatory) return '';
  if (typeof value!=='string' || !value.trim() && mandatory || value.length>max || /[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(value)) throw new Error(`Invalid ${label}.`);
  return keepWhitespace?value:value.trim();
}
function id(value:CellValue|undefined,label:string) {
  const result=word(value,36,label).toLowerCase();
  if (result && !UUID.test(result)) throw new Error(`Invalid ${label}.`);
  return result;
}
function num(value:CellValue|undefined,min:number,max:number,label:string,step=1) {
  if (typeof value!=='number' || !Number.isFinite(value) || value<min || value>max || Math.abs(value/step-Math.round(value/step))>1e-7) throw new Error(`Invalid ${label}.`);
  return value;
}
function bool(value:CellValue|undefined,label:string, fallback?:boolean) {
  if (!present(value) && fallback!==undefined) return fallback;
  if (value===true || String(value).toLowerCase()==='true') return true;
  if (value===false || String(value).toLowerCase()==='false') return false;
  throw new Error(`Use TRUE or FALSE for ${label}.`);
}
function itemType(value:CellValue|undefined) {
  const result=nameKey(word(value,20,'type',true));
  if (!ITEM_TYPES.some(entry=>entry===result)) throw new Error(`Unknown item type: ${result}.`);
  return result;
}
function rarity(value:CellValue|undefined) {
  const result=rarityOptions.find(entry=>nameKey(entry)===nameKey(value));
  if (!result) throw new Error(`Unknown rarity: ${str(value)}.`);
  return result;
}
function json(value:CellValue|undefined,kind:'list'|'object'):Json {
  const raw=word(value,30000,kind);
  if (!raw) return kind==='list' ? []:{};
  let result;
  try {result=JSON.parse(raw);} catch {throw new Error(`Invalid JSON ${kind}.`);}
  if (kind==='list' ? !Array.isArray(result) || result.length>24 || result.some(entry=>typeof entry!=='string'||entry.length>160)
    : !result || typeof result!=='object' || Array.isArray(result)) throw new Error(`Invalid JSON ${kind}.`);
  if (kind==='object') {
    const {effects,abilities,legendaryWeapon,grantDefaults,...flat}=result;
    if (effects!==undefined && (!Array.isArray(effects)||effects.length>128||effects.some(entry=>!entry||typeof entry.stat!=='string'||!['flat','percent'].includes(entry.mode)||typeof entry.value!=='number'||!Number.isFinite(entry.value)||Math.abs(entry.value)>10000))
      || abilities!==undefined && (!Array.isArray(abilities)||abilities.length>32||abilities.some(entry=>!entry||!['active','passive'].includes(entry.kind)||typeof entry.name!=='string'||!entry.name.trim()||typeof entry.description!=='string'||!entry.description.trim()))
      || legendaryWeapon!==undefined && typeof legendaryWeapon!=='boolean'
      || grantDefaults!==undefined && (!grantDefaults||typeof grantDefaults!=='object'||Array.isArray(grantDefaults))
      || Object.values(flat).some(entry=>typeof entry!=='number'||!Number.isInteger(entry)||Math.abs(entry)>10000)) throw new Error('Invalid modifiers, abilities, or starting forge properties.');
  }
  return result as Json;
}
function conversion(row:CellValue[],from:number) {
  const convertible=bool(row[from],'convertible',false);
  const convertScaleItem=convertible ? word(row[from+1],120,'conversion material',true):'';
  const convertScaleNumber=convertible ? num(row[from+2],0.5,999,'scale quantity',0.5):0;
  const dragonFragment=bool(row[from+3],'Dragonscale fragment',false);
  return {convertible,convertScaleItem,convertScaleNumber,dragonFragment};
}
const noConversion={convertible:false,convertScaleItem:'',convertScaleNumber:0,dragonFragment:false};
function convFor(state:WorkbookState,name:string):DocumentRow {
  const existing=state.conversions.find(entry=>nameKey(entry.name)===nameKey(name));
  if (!existing) return noConversion;
  return Object.fromEntries(Object.keys(noConversion).map(key=>[key,existing[key]??noConversion[key as keyof typeof noConversion]]));
}
export function workbookRows(state:WorkbookState, order?:string[]) {
  if (state.loot.length>TOOL_CAPACITY) throw new Error('Excel supports up to 999 configured loot entries.');
  const catalogById=new Map(state.catalog.map(entry=>[keyOf(entry),entry]));
  const rank=new Map(order?.map((name,index)=>[nameKey(name),index]));
  const loot=[...state.loot].sort((a,b)=>(rank.get(nameKey(a.name))??Infinity)-(rank.get(nameKey(b.name))??Infinity)||0);
  return {
    loot:[LOOT_HEADERS,...loot.map(row=>{
      const item=catalogById.get(str(row.catalogId));
      const details=convFor(state,str(row.name));
      return [row.name,row.type,(row.biomes as string[]).join(', '),row.minDifficulty,row.maxDifficulty,row.rarity,
        row.active ? row.weight:0,row.minQuantity,row.maxQuantity,row.towerBaseOnly,row.stackable,details.convertible,
        details.convertScaleItem,details.convertScaleNumber || null,details.dragonFragment,item?.canBeEnhanced ?? false,item?.canBeEnchanted ?? false,
        row.id,row.active,row.active ? null:row.weight,row.ascendantApproved ?? false,row.catalogId,row.notes ?? '',row.rollQuantityStep ?? 1] as CellValue[];
    })],
    details:[DETAILS,...state.catalog.map(item=>{
      const info={...item,...convFor(state,str(item.name))};
      return DETAIL_FIELDS.map(field => field==='properties'||field==='defaultModifiers' ? JSON.stringify(info[field] ?? (field==='properties' ? []:{})) : (info[field] ?? null) as CellValue);
    })]
  };
}
export async function exportItemWorkbook(state:WorkbookState) {
  const original=await templateBytes();
  const template=loadSheets(await readPackage(original));
  if (state.settings && Object.keys(state.settings).length) {
    const expected=parseLootWorkbook(original).settings;
    const comparisonFields=Object.keys(expected).filter(key=>key!=='sourceFormulas');
    if(comparisonFields.some(key=>!same(state.settings?.[key],(expected as DocumentRow)[key]))) {
      throw new Error('The site uses different generator settings from the preserved Excel template. Reconcile those settings before exporting.');
    }
  }
  const order=rowData(template.sheets[0].doc,template.strings,BASE_HEADERS.length,TOOL_CAPACITY+1).slice(1)
    .map(row=>LEGACY_NAMES[nameKey(row.values[0])]??str(row.values[0]));
  const {loot,details}=workbookRows(state,order);
  return writeWorkbook(loot,details);
}

export async function compareItemWorkbook(file:Buffer,state:WorkbookState):Promise<WorkbookReview> {
  const source=loadSheets(await readPackage(file)), template=loadSheets(await templatePackage());
  const warnings=workbookDifferences(source,template);
  const table=rowData(source.sheets[0].doc,source.strings,LOOT_HEADERS.length,TOOL_CAPACITY+1);
  const full=Boolean(source.sheets[4]);
  const validHeaders=(actual:typeof table[number]|undefined,expected:string[])=>actual?.row===1 && expected.every((title,index)=>nameKey(actual.values[index])===nameKey(title));
  if (!validHeaders(table[0],full?LOOT_HEADERS:BASE_HEADERS)) throw new Error('The Loot Table headers do not match the supported layout.');
  const review:WorkbookReview={fingerprint:state.fingerprint,changes:[],warnings,errors:[],unchanged:0,legacy:!full};
  const catalogById=new Map(state.catalog.map(entry=>[keyOf(entry),entry]));
  const lootById=new Map(state.loot.map(entry=>[keyOf(entry),entry]));
  const matchName=(entries:DocumentRow[],name:string)=>{
    const matches=entries.filter(entry=>nameKey(entry.name)===nameKey(name));
    if (matches.length>1) throw new Error(`Ambiguous name ${name}. Use the stable ID from a current export.`);
    return matches[0];
  };
  const proposals=new Map<string,{now?:DocumentRow; next:DocumentRow; recipe?:DocumentRow; at:string}>();
  const seenLoot=new Set<string>(), seenLootNames=new Set<string>(), fullNames=new Map<string,string[]>();
  const compare=(current:DocumentRow|undefined,next:DocumentRow,fields:{label:string;before:Json;after:Json}[],prefix='')=>{
    const changes=Object.fromEntries(Object.entries(next).filter(([field,value])=>!same(current?.[field],value)));
    for (const [field,value] of Object.entries(changes)) fields.push({label:prefix+field,before:current?.[field]??null,after:value});
    return changes;
  };
  if (full) {
    const detail=rowData(source.sheets[4].doc,source.strings,DETAILS.length,3001);
    if (!validHeaders(detail[0],DETAILS)) throw new Error('The Item Details headers do not match the supported layout.');
    for (const {row,values:v} of detail.slice(1)) try {
      const key=id(v[0],'catalog ID');
      const name=word(v[1],120,'item name',true), type=itemType(v[2]);
      const now=key?catalogById.get(key):matchName(state.catalog,name);
      if (key&&!now) throw new Error('Unknown catalog ID. Leave the ID blank for new definitions.');
      const next={name,type,rarity:rarity(v[3]),category:word(v[4],80,'category'),notes:word(v[5],1500,'description',false,true),material:word(v[6],80,'material'),
        quantityStep:num(v[7],0.5,1,'quantity step',0.5),stackable:bool(v[8],'stackability'),isTwoHanded:bool(v[9],'handedness'),
        storageCapacity:num(v[10],0,500,'storage capacity'),visualIcon:present(v[11]) ? itemType(v[11]):'',active:bool(v[12],'catalog active'),
        order:num(v[13],-2147483648,2147483647,'display order'),canBeEnhanced:bool(v[14],'can be enhanced'),canBeEnchanted:bool(v[15],'can be enchanted'),
        properties:json(v[16],'list'),defaultModifiers:json(v[17],'object')};
      const ref=now?keyOf(now):'new:'+nameKey(name);
      if (proposals.has(ref)) throw new Error('Duplicate catalog identifier or name.');
      proposals.set(ref,{now,next,recipe:conversion(v,18),at:`Item Details row ${row}`});
      fullNames.set(nameKey(name),[...(fullNames.get(nameKey(name))??[]),ref]);
    } catch(cause){review.errors.push(`Item Details row ${row}: ${(cause as Error).message}`);}
  }
  for (const {row,values:v} of table.slice(1)) try {
    const raw=word(v[0],120,'item name',true);
    const name=full ? raw : LEGACY_NAMES[nameKey(raw)]??raw;
    const statedType=itemType(v[1]), type=full?statedType:categoryToItemType(statedType,name);
    const proposedRarity=rarity(v[5]);
    const lootId=id(v[17],'loot ID'), catalogId=id(v[21],'catalog ID');
    const existing=lootId ? lootById.get(lootId):matchName(state.loot,name);
    if (lootId&&!existing) throw new Error('Unknown loot ID. Leave it blank for a new loot entry.');
    if ((existing&&seenLoot.has(keyOf(existing)))||seenLootNames.has(nameKey(name))) throw new Error('Duplicate loot entry.');
    if (existing) seenLoot.add(keyOf(existing));
    seenLootNames.add(nameKey(name));
    const configuredId=catalogId||str(existing?.catalogId);
    const fullMatches=fullNames.get(nameKey(name))??[];
    if (!configuredId && fullMatches.length>1) throw new Error('Multiple catalog definitions match this loot row. Enter a Catalog ID.');
    const presentItem=configuredId ? catalogById.get(configuredId) :matchName(state.catalog,name);
    if (catalogId&&!presentItem) throw new Error('Unknown catalog ID.');
    if (catalogId && existing?.catalogId && catalogId!==existing.catalogId) throw new Error('Cannot reassign an existing loot ID to a different item.');
    const ref=configuredId||fullMatches[0]||(presentItem ? keyOf(presentItem):'new:'+nameKey(name));
    const found=proposals.get(ref);
    const cellWeight=num(v[6],0,1e9,'loot weight',0.000001);
    const explicitlyEligible=present(v[18]);
    const active=bool(v[18],'loot eligibility',Boolean(existing?.active));
    const weight=(!active && cellWeight===0 && present(v[19])) ? num(v[19],0,1e9,'configured weight',0.000001):cellWeight;
    const ascendantApproved=bool(v[20],'Ascendant weight confirmation',Boolean(existing?.ascendantApproved));
    const biomes=word(v[2],250,'biomes',true).split(',').map(name=>name.trim());
    if (!biomes.length || biomes.some(name=>!state.biomes.includes(name)) || new Set(biomes).size!==biomes.length) throw new Error('Unknown or duplicate biomes.');
    const minDifficulty=num(v[3],1,100,'minimum difficulty'), maxDifficulty=num(v[4],minDifficulty,100,'maximum difficulty');
    if (!state.difficulties.includes(minDifficulty)||!state.difficulties.includes(maxDifficulty)) throw new Error('Difficulty is not in the approved Settings.');
    const legacyMinimum=type==='ore'||type==='material'?0.5:1;
    const legacyZero=!full&&cellWeight===0&&v[7]===0&&v[8]===0;
    const minQuantity=legacyZero?legacyMinimum:num(v[7],full?0.5:legacyMinimum,1e9,'min quantity',0.5);
    const maxQuantity=legacyZero?legacyMinimum:num(v[8],minQuantity,1e9,'max quantity',0.5);
    const stackable=bool(v[10],'stackability');
    const knownRecipe=convFor(state,name);
    const recipe=conversion([v[11],v[12]??(!full?knownRecipe.convertScaleItem as CellValue:null),
      v[13]??(!full?knownRecipe.convertScaleNumber as CellValue:null),v[14]],0);
    const forge={canBeEnhanced:bool(v[15],'enhanceable',false),canBeEnchanted:bool(v[16],'enchantable',false)};
    if (found) {
      const reconcile=(field:string,lootValue:Json)=>{
        const detail=found.next[field], baseline=found.now?.[field], oldLoot=existing?.[field] ?? baseline;
        if (same(lootValue,oldLoot) || same(lootValue,detail)) return;
        if (same(detail,baseline)) found.next[field]=lootValue;
        else throw new Error(`Conflicting ${field} edits in Loot Table and Item Details.`);
      };
      for (const [field,value] of Object.entries({name,type,rarity:proposedRarity,stackable,...forge})) reconcile(field,value);
      const base=convFor(state,str(found.now?.name??name));
      if (!same(recipe,base) && !same(recipe,found.recipe)) {
        if (same(found.recipe,base)) found.recipe=recipe;
        else throw new Error('Conflicting conversion changes in Loot Table and Item Details.');
      }
    } else proposals.set(ref,{now:presentItem,next:{name,type,rarity:proposedRarity,stackable,...forge,
      ...(presentItem ? {} : {quantityStep:1,...(type==='storage'?{storageCapacity:6}:{})})},recipe,at:`Loot Table row ${row}`});
    const proposed=proposals.get(ref)!;
    const finalName=str(proposed.next.name),finalRarity=str(proposed.next.rarity);
    if ((active && finalRarity==='Ascendant' && (!ascendantApproved||weight<=0))) throw new Error('Ascendant loot needs its own positive weight and explicit Ascendant approval.');
    if (!existing && !explicitlyEligible) {
      // Extra definitions from a legacy file are catalog-only until separately enabled.
      continue;
    }
    const loot:DocumentRow={name:finalName,type:str(proposed.next.type),rarity:finalRarity,biomes,minDifficulty,maxDifficulty,weight,minQuantity,maxQuantity,
      active,towerBaseOnly:bool(v[9],'tower/base only'),stackable:Boolean(proposed.next.stackable),ascendantApproved,
      notes:full ? word(v[22],1500,'loot notes',false,true):existing?.notes??''};
    // Leave known legacy differences alone unless the source edits that field.
    for (const field of ['name','type','rarity','stackable']) {
      if (full && existing && same(proposed.next[field],proposed.now?.[field]) && !same(existing[field],proposed.now?.[field])
        && same(({name,type,rarity:proposedRarity,stackable} as DocumentRow)[field],existing[field])) loot[field]=existing[field];
    }
    const fields:WorkbookChange['fields']=[];
    compare(existing,loot,fields,'Loot: ');
    if (fields.length) review.changes.push({key:'loot:'+ref,name:finalName,kind:existing?'modified':'new',fields,catalogId:proposed.now&&keyOf(proposed.now),lootId:existing&&keyOf(existing),loot});
  } catch(cause){review.errors.push(`Loot Table row ${row}: ${(cause as Error).message}`);}
  for (const [key,entry] of proposals) {
    const name=str(entry.next.name);
    const fields:WorkbookChange['fields']=[];
    const patch=compare(entry.now,entry.next,fields);
    const conversion=entry.recipe && !same(entry.recipe,convFor(state,str(entry.now?.name??name))) ? entry.recipe :undefined;
    if (conversion) compare(convFor(state,str(entry.now?.name??name)),conversion,fields,'Conversion: ');
    const lootChange=review.changes.find(change=>change.key==='loot:'+key);
    if (lootChange) review.changes.splice(review.changes.indexOf(lootChange),1);
    if (!fields.length && !lootChange) {review.unchanged++;continue;}
    review.changes.push({key,name,kind:entry.now?'modified':'new',fields:[...fields,...(lootChange?.fields??[])],
      catalogId:entry.now&&keyOf(entry.now),patch:Object.keys(patch).length?{...patch,...(entry.now?{expectedRevision:entry.now.revision}:{})}:undefined,
      conversion,loot:lootChange?.loot,lootId:lootChange?.lootId});
  }
  if(full) for (const entry of state.catalog) if (!proposals.has(keyOf(entry))) {
    review.changes.push({key:'missing:'+keyOf(entry),name:str(entry.name),kind:'missing',fields:[],catalogId:keyOf(entry)});
  }
  for (const entry of state.loot) if (!seenLoot.has(keyOf(entry))) {
    review.changes.push({key:'missing-loot:'+keyOf(entry),name:str(entry.name),kind:'missing',fields:[],lootId:keyOf(entry)});
  }
  return review;
}
