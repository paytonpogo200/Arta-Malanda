import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { Readable } from 'node:stream';
import { DOMParser, XMLSerializer, type Document, type Element } from '@xmldom/xmldom';
import { fromBuffer, type ZipFile } from 'yauzl';
import { ZipFile as OutputZip } from 'yazl';

export const MAX_UPLOAD = 900_000;
const MAX_EXPANDED = 12_000_000;
const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const SHEETS = ['Loot Table','Generator','Roll Helper','Settings'];
export const TOOL_CAPACITY = 999;
export const BASE_RANGE = 255;
export type CellValue = string | number | boolean | null;

export async function readPackage(bytes: Buffer) {
  if (bytes.length > MAX_UPLOAD || !bytes.subarray(0,4).equals(Buffer.from([80,75,3,4]))) throw new Error('Choose a valid .xlsx file under 900 KB.');
  return new Promise<Map<string, Buffer>>((resolve,reject) => {
    fromBuffer(bytes,{lazyEntries:true,strictFileNames:true,validateEntrySizes:true},(error,archive) => {
      if (error) {reject(error);return;}
      const zip=archive as ZipFile;
      const parts=new Map<string,Buffer>();
      let total=0;
      const fail=(error:unknown) => {zip.close();reject(error);};
      zip.on('error',fail);
      zip.on('end',() => resolve(parts));
      if (zip.entryCount>150) {fail(new Error('This workbook contains too many ZIP parts.'));return;}
      zip.on('entry',entry => {
        const name=entry.fileName;
        total+=entry.uncompressedSize;
        if (total>MAX_EXPANDED || parts.has(name)
          || !/^(?:\[Content_Types\]\.xml|_rels\/\.rels|(?:xl|docProps)\/[\w./-]+\.(?:xml|rels))$/.test(name)
          || /(?:^|\/)(?:externalLinks|activeX|embeddings|macrosheets|queryTables)\//i.test(name)) {
          fail(new Error('Workbook contains duplicate, oversized, or unsupported parts.'));return;
        }
        zip.openReadStream(entry,(cause,stream) => {
          if (cause || !stream) {fail(cause);return;}
          const chunks:Buffer[]=[];
          let count=0;
          stream.on('error',fail);
          stream.on('data',(chunk:Buffer) => {
            count+=chunk.length;
            if (count>entry.uncompressedSize || count>MAX_EXPANDED) {stream.destroy(new Error('Workbook part exceeds its size limit.'));return;}
            chunks.push(chunk);
          });
          stream.on('end',() => {parts.set(name,Buffer.concat(chunks));zip.readEntry();});
        });
      });
      zip.readEntry();
    });
  });
}

export function encodePackage(parts:Map<string,Buffer>) {
  const zip=new OutputZip();
  for (const [name,bytes] of parts) zip.addBuffer(bytes,name,{mtime:new Date('2000-01-01T00:00:00Z')});
  zip.end();
  return new Promise<Buffer>((resolve,reject) => {
    const chunks:Buffer[]=[];
    (zip.outputStream as Readable).on('data',(chunk:Buffer) => chunks.push(chunk)).on('end',() => resolve(Buffer.concat(chunks))).on('error',reject);
  });
}

export const elements=(parent:Document|Element,tag:string) => Array.from(parent.getElementsByTagNameNS('*',tag));
const first=(parent:Document|Element,tag:string) => elements(parent,tag)[0];
const required=(value:string|null|undefined,message:string) => {if (!value) throw new Error(message);return value;};
export function parseXML(parts:Map<string,Buffer>,path:string) {
  const contents=required(parts.get(path)?.toString('utf8'),`Missing workbook part: ${path}.`);
  if (/<!DOCTYPE|<!ENTITY/i.test(contents)) throw new Error('XML document types and entities are not supported.');
  return new DOMParser({onError:(_level,message) => {throw new Error(`Invalid workbook XML: ${message}`);}}).parseFromString(contents,'text/xml');
}
function save(parts:Map<string,Buffer>,path:string,doc:Document) {
  parts.set(path,Buffer.from(new XMLSerializer().serializeToString(doc)));
}

export function loadSheets(parts:Map<string,Buffer>) {
  const workbook=parseXML(parts,'xl/workbook.xml');
  const rels=parseXML(parts,'xl/_rels/workbook.xml.rels');
  const byId=new Map(elements(rels,'Relationship').map(rel => [rel.getAttribute('Id'),rel]));
  for (const [name] of parts) if (name.endsWith('.rels') && elements(parseXML(parts,name),'Relationship').some(rel => rel.getAttribute('TargetMode')==='External')) {
    throw new Error('External workbook relationships are not supported.');
  }
  if (!elements(parseXML(parts,'[Content_Types].xml'),'Override').some(part => part.getAttribute('PartName')==='/xl/workbook.xml'
    && part.getAttribute('ContentType')==='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml')) {
    throw new Error('Only standard .xlsx workbooks are supported.');
  }
  const sheets=elements(workbook,'sheet').map(sheet => {
    const name=required(sheet.getAttribute('name'),'A worksheet has no name.');
    const rel=byId.get(sheet.getAttributeNS(REL,'id'));
    const target=required(rel?.getAttribute('Target'),`Missing worksheet: ${name}.`);
    const path=target.startsWith('/') ? target.slice(1) : 'xl/'+target;
    if (!/^xl\/worksheets\/[\w.-]+\.xml$/.test(path) || rel?.getAttribute('Type')!==REL+'/worksheet') throw new Error('Invalid worksheet reference.');
    return {name,path,doc:parseXML(parts,path)};
  });
  if (sheets.length<4 || sheets.length>5 || SHEETS.some((name,index) => sheets[index].name!==name)
    || (sheets[4] && sheets[4].name!=='Item Details') || new Set(sheets.map(sheet=>sheet.path)).size!==sheets.length) {
    throw new Error('Keep Loot Table, Generator, Roll Helper, and Settings in their original order, with optional Item Details last.');
  }
  const strings=parts.has('xl/sharedStrings.xml') ? elements(parseXML(parts,'xl/sharedStrings.xml'),'si').map(s => elements(s,'t').map(t=>t.textContent).join('')) : [];
  return {workbook,rels,sheets,strings};
}

export function getCellValue(cell:Element,strings:string[]):CellValue {
  const raw=first(cell,'v')?.textContent ?? '';
  const type=cell.getAttribute('t');
  if (type==='s') {
    if (!/^\d+$/.test(raw) || typeof strings[Number(raw)]!=='string') throw new Error('Invalid shared string reference.');
    return strings[Number(raw)];
  }
  if (type==='inlineStr') return elements(cell,'t').map(entry=>entry.textContent).join('');
  if (type==='b') {
    if (raw==='1' || raw==='0') return raw==='1';
    throw new Error('Invalid spreadsheet checkbox value.');
  }
  if (type==='str') return raw;
  if (type==='e') throw new Error(`Spreadsheet error at ${cell.getAttribute('r')}.`);
  if (!raw) return null;
  if (!Number.isFinite(Number(raw))) throw new Error('Invalid numeric cell.');
  return Number(raw);
}

export function rowData(doc:Document, strings:string[], width:number, limit:number) {
  const result:{row:number; values:CellValue[]}[]=[];
  const seen=new Set<number>();
  for (const row of elements(doc,'row')) {
    const number=Number(row.getAttribute('r'));
    if (!Number.isInteger(number) || number<1 || seen.has(number)) throw new Error('Invalid or duplicate worksheet row.');
    seen.add(number);
    const values:CellValue[]=Array(width).fill(null);
    const columns=new Set<number>();
    for (const cell of elements(row,'c')) {
      const address=required(cell.getAttribute('r'),'A worksheet cell has no address.');
      const match=/^([A-Z]+)(\d+)$/.exec(address);
      if (!match || Number(match[2])!==number) throw new Error(`Invalid worksheet address: ${address}.`);
      const index=Array.from(match[1]).reduce((previous,value) => previous*26+value.charCodeAt(0)-64,0)-1;
      if (first(cell,'f')) throw new Error(`Use literal values, not a formula, at ${address}.`);
      const val=getCellValue(cell,strings);
      if (val===null || val==='') continue;
      if (index>=width || number>limit || columns.has(index)) throw new Error(`Unexpected data at ${address}.`);
      columns.add(index);
      values[index]=val;
    }
    if (columns.size) result.push({row:number,values});
  }
  return result.sort((a,b)=>a.row-b.row);
}

const colName=(index:number):string => index<26 ? String.fromCharCode(65+index) : colName(Math.floor(index/26)-1)+colName(index%26);
export function putRows(doc:Document,values:CellValue[][], width:number) {
  const data=first(doc,'sheetData');
  const existing=new Map(elements(data,'row').map(row=>[Number(row.getAttribute('r')),row]));
  for (let index=0;index<Math.max(values.length,existing.size);index++) {
    let row=existing.get(index+1);
    if (!row) {
      if (!values[index]) continue;
      row=doc.createElementNS(NS,'row');
      row.setAttribute('r',String(index+1));
      data.appendChild(row);
    }
    const old=new Map(elements(row,'c').map(cell=>[cell.getAttribute('r'),cell]));
    for (let col=0;col<width;col++) {
      const ref=colName(col)+(index+1);
      let cell=old.get(ref);
      const value=values[index]?.[col];
      if (value==null || value==='') {
        if (cell) {while(cell.firstChild) cell.removeChild(cell.firstChild);cell.removeAttribute('t');}
        continue;
      }
      if (!cell) {
        cell=doc.createElementNS(NS,'c');
        cell.setAttribute('r',ref);
        const next=elements(row,'c').find(other => {
          const otherCol=other.getAttribute('r')?.replace(/\d+$/,'') ?? '';
          return otherCol.length>colName(col).length || (otherCol.length===colName(col).length && otherCol>colName(col));
        });
        row.insertBefore(cell,next ?? null);
      } else while(cell.firstChild) cell.removeChild(cell.firstChild);
      if (typeof value==='string') {
        cell.setAttribute('t','inlineStr');
        const container=doc.createElementNS(NS,'is');
        const t=doc.createElementNS(NS,'t');
        t.setAttribute('xml:space','preserve');
        t.textContent=value;
        container.appendChild(t);cell.appendChild(container);
      } else {
        cell.setAttribute('t',typeof value==='boolean' ? 'b':'n');
        const v=doc.createElementNS(NS,'v');
        v.textContent=typeof value==='boolean' ? String(Number(value)) : String(value);
        cell.appendChild(v);
      }
    }
  }
}

function compatibleFormula(value:string):string {
  if(value.length>8192 || (value.match(/SWITCH\(/g)?.length??0)>16) return value;
  const formula=value.replace(/_xlfn\.SWITCH\(/g,'SWITCH(');
  const start=formula.lastIndexOf('SWITCH(');
  if(start<0) return formula;
  let depth=0,quoted=false,begin=start+'SWITCH('.length, end=begin;
  const args:string[]=[];
  for(;end<formula.length;end++){
    const character=formula[end];
    if(character==='"') quoted=!quoted;
    if(quoted) continue;
    if(character==='(') depth++;
    if(character===')' && depth===0){args.push(formula.slice(begin,end));break;}
    if(character===')') depth--;
    if(character===',' && depth===0){args.push(formula.slice(begin,end));begin=end+1;}
  }
  const selector=args[0];
  if(args.length<3 || !/^\$[A-Z]+\$\d+$/.test(selector)) return value;
  const defaulted=args.length%2===0;
  let result=defaulted?args.at(-1)!:'NA()';
  for(let index=args.length-(defaulted?3:2);index>0;index-=2) result=`IF(${selector}=${args[index]},${args[index+1]},${result})`;
  return compatibleFormula(formula.slice(0,start)+result+formula.slice(end+1));
}

const colIndex=(column:string)=>Array.from(column).reduce((sum,char)=>sum*26+char.charCodeAt(0)-64,0)-1;
function relativeFormula(value:string,source:string,target:string) {
  const [,fromCol,fromRow]=/^([A-Z]+)(\d+)$/.exec(source)??[];
  const [,toCol,toRow]=/^([A-Z]+)(\d+)$/.exec(target)??[];
  if(!fromCol||!toCol) return value;
  const rowDelta=Number(toRow)-Number(fromRow),colDelta=colIndex(toCol)-colIndex(fromCol);
  return value.replace(/"(?:[^"]|"")*"|'(?:[^']|'')*'|(?<![\w.])([$]?)([A-Z]{1,3})([$]?)([1-9]\d*)(?![\w.(])/gi,
    (match:string,absoluteCol:string,column:string,absoluteRow:string,row:string)=>{
      if(!column) return match;
      const nextCol=colIndex(column.toUpperCase())+(absoluteCol?0:colDelta);
      const nextRow=Number(row)+(absoluteRow?0:rowDelta);
      if(nextCol<0||nextCol>16383||nextRow<1||nextRow>1048576) return '#REF!';
      return absoluteCol+colName(nextCol)+absoluteRow+nextRow;
    });
}
function formulaShape(doc:Document) {
  const formulas=elements(doc,'f').filter(f=>f.parentNode?.nodeName==='c'||(f.parentNode as Element|null)?.localName==='c');
  const anchors=new Map(formulas.filter(f=>f.getAttribute('t')==='shared'&&f.textContent)
    .map(f=>[f.getAttribute('si'),{text:f.textContent??'',address:(f.parentNode as Element).getAttribute('r')??''}]));
  return new Map(formulas.map(f=>{
    const cell=f.parentNode as Element;
    const address=cell.getAttribute('r')??'', type=f.getAttribute('t');
    const group=type==='shared'?anchors.get(f.getAttribute('si')):undefined;
    const content=f.textContent||(group?relativeFormula(group.text,group.address,address):'');
    const attributes=Array.from(f.attributes).filter(attr=>!['ca','aca'].includes(attr.name)&&!(type==='shared'&&['t','ref','si'].includes(attr.name))
      && !(type==='array'&&f.getAttribute('ref')===address&&['t','ref'].includes(attr.name)));
    return [address,JSON.stringify([compatibleFormula(content),...attributes.map(attr=>[attr.name,attr.value]).sort()])];
  }));
}
function allowHalfUnits(generator:Document) {
  for(const formula of elements(generator,'f')) {
    const row=/^C(\d+)$/.exec((formula.parentNode as Element).getAttribute('r')??'')?.[1];
    if(!row) continue;
    const quantityStep=`IF(INDEX('Loot Table'!$X:$X,MATCH($B${row},'Loot Table'!$A:$A,0))=0.5,2,1)`;
    const min=`INDEX('Loot Table'!$H:$H,MATCH($B${row},'Loot Table'!$A:$A,0))`;
    const max=`INDEX('Loot Table'!$I:$I,MATCH($B${row},'Loot Table'!$A:$A,0))`;
    const original=formula.textContent??'';
    formula.textContent=original.replace(`RANDBETWEEN(${min},${max})`,
      `RANDBETWEEN(${min}*${quantityStep},${max}*${quantityStep})/${quantityStep}`);
  }
}
export function expandRange(generator:Document,helper:Document,last:number) {
  if (last<=BASE_RANGE) return;
  if (last>TOOL_CAPACITY+1) throw new Error('The Excel generator supports up to 999 loot rows.');
  for (const f of elements(generator,'f')) {
    f.textContent=(f.textContent ?? '').replace(/(\$[KMN]\$)255\b/g,(_,prefix:string)=>prefix+last);
  }
  const rows=new Map(elements(helper,'row').map(row=>[Number(row.getAttribute('r')),row]));
  const end=rows.get(BASE_RANGE)!;
  const base=new Map(elements(end,'c').map(cell=>[cell.getAttribute('r')?.replace(/\d+$/,''),cell]));
  const texts:Record<string,string>={L:'SUM($K$2:K255)',M:'IF(K255>0,L254,M254)',N:'IF(K255>0,A255,N254)'};
  for (const col of ['J','K']) texts[col]=first(base.get(col)!,'f').textContent ?? '';
  for (let row=BASE_RANGE+1;row<=last;row++) {
    const target=rows.get(row);
    if (!target) throw new Error('Workbook template is missing a prepared helper row.');
    for (const col of Object.keys(texts).sort()) {
      const formula=texts[col];
      let cell=elements(target,'c').find(c=>c.getAttribute('r')===col+row);
      if (!cell) {cell=helper.createElementNS(NS,'c');target.appendChild(cell);}
      cell.setAttribute('r',col+row);cell.removeAttribute('t');
      const style=base.get(col)?.getAttribute('s');
      if (style) cell.setAttribute('s',style);
      while(cell.firstChild) cell.removeChild(cell.firstChild);
      const f=helper.createElementNS(NS,'f');
      f.textContent=formula.replace(/(\$?[A-Z]+\$?)(254|255)\b/g,(_,c:string,n:string)=>c+(Number(n)+row-BASE_RANGE));
      cell.appendChild(f);
    }
  }
}

export function templateBytes() {
  return readFile(join(process.cwd(),'src/features/exploration/loot-workbook-template.xlsx'));
}
export async function templatePackage() {
  return readPackage(await templateBytes());
}

export function workbookDifferences(upload:ReturnType<typeof loadSheets>,template:ReturnType<typeof loadSheets>) {
  const messages:string[]=[];
  const expected=template.sheets;
  const received=upload.sheets;
  const lastRef=Array.from(formulaShape(received[1].doc).values()).join(' ').match(/\$K\$2:\$K\$(\d+)/)?.[1];
  if (lastRef && Number(lastRef)>BASE_RANGE && Number(lastRef)<=TOOL_CAPACITY+1) expandRange(expected[1].doc,expected[2].doc,Number(lastRef));
  if (elements(received[0].doc,'c').some(cell=>/^X[1-9]\d*$/.test(cell.getAttribute('r')??'') && getCellValue(cell,upload.strings)===0.5)) {
    allowHalfUnits(expected[1].doc);
  }
  for (const index of [1,2,3]) {
    const a=formulaShape(expected[index].doc), b=formulaShape(received[index].doc);
    const differences=Array.from(new Set([...a.keys(),...b.keys()])).filter(key=>a.get(key)!==b.get(key));
    if (differences.length) messages.push(`${expected[index].name}: ${differences.length} formula changes (${differences.slice(0,10).join(', ')}).`);
  }
  const validation=(doc:Document) => elements(doc,'dataValidation').map(el=>[
    el.getAttribute('sqref')??first(el,'sqref')?.textContent,
    el.getAttribute('type'),first(el,'formula1')?.textContent?.replace(/^=/,''),
    first(el,'formula2')?.textContent?.replace(/^=/,'')
  ]).sort();
  if(JSON.stringify(validation(received[1].doc))!==JSON.stringify(validation(expected[1].doc))) messages.push('Generator dropdown rules changed.');
  const names=(doc:Document)=>elements(doc,'definedName').map(el=>[el.getAttribute('name'),el.textContent]).sort();
  if(JSON.stringify(names(upload.workbook))!==JSON.stringify(names(template.workbook))) messages.push('Workbook named ranges changed.');
  try {
    if(JSON.stringify(rowData(received[3].doc,upload.strings,5,50))!==JSON.stringify(rowData(expected[3].doc,template.strings,5,50))) messages.push('Settings values changed.');
  } catch {messages.push('The Settings sheet contains unsupported data.');}
  return messages;
}

export async function writeWorkbook(loot:CellValue[][],details:CellValue[][]) {
  const parts=await templatePackage();
  const {workbook,rels,sheets}=loadSheets(parts);
  putRows(sheets[0].doc,loot,loot[0].length);
  const last=Math.max(BASE_RANGE,loot.length);
  expandRange(sheets[1].doc,sheets[2].doc,last);
  if(loot.some(row=>row[23]===0.5)) allowHalfUnits(sheets[1].doc);
  // Equivalent IF branches keep the four original selector formulas usable in older Excel.
  for(const f of elements(sheets[1].doc,'f')) {
    const formula=f.textContent??'';
    if (formula.includes('SWITCH(')) f.textContent=compatibleFormula(formula);
  }
  save(parts,sheets[0].path,sheets[0].doc);
  save(parts,sheets[1].path,sheets[1].doc);
  if (last>BASE_RANGE) save(parts,sheets[2].path,sheets[2].doc);
  const types=parseXML(parts,'[Content_Types].xml');
  const extra=new DOMParser().parseFromString(`<worksheet xmlns="${NS}"><sheetViews><sheetView workbookViewId="0"><pane xSplit="2" ySplit="1" topLeftCell="C2" activePane="bottomRight" state="frozen"/></sheetView></sheetViews><cols><col min="1" max="1" width="39" customWidth="1"/><col min="2" max="2" width="35" customWidth="1"/><col min="3" max="${details[0].length}" width="20" customWidth="1"/></cols><sheetData/></worksheet>`,'text/xml');
  const sheet=workbook.createElementNS(NS,'sheet');
  sheet.setAttribute('name','Item Details');sheet.setAttribute('sheetId','5');sheet.setAttributeNS(REL,'r:id','rId9');first(workbook,'sheets').appendChild(sheet);
  const calc=first(workbook,'calcPr');
  if (calc) calc.setAttribute('fullCalcOnLoad','1');
  const rel=rels.createElementNS(rels.documentElement!.namespaceURI,'Relationship');
  rel.setAttribute('Id','rId9');rel.setAttribute('Type',REL+'/worksheet');rel.setAttribute('Target','worksheets/sheet5.xml');rels.documentElement!.appendChild(rel);
  const override=types.createElementNS(types.documentElement!.namespaceURI,'Override');
  override.setAttribute('PartName','/xl/worksheets/sheet5.xml');override.setAttribute('ContentType','application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml');types.documentElement!.appendChild(override);
  putRows(extra,details,details[0].length);
  save(parts,'xl/workbook.xml',workbook);save(parts,'xl/_rels/workbook.xml.rels',rels);save(parts,'[Content_Types].xml',types);save(parts,'xl/worksheets/sheet5.xml',extra);
  return encodePackage(parts);
}
