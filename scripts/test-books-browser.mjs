import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';
import sharp from 'sharp';
import { booksDatabase,legacyBooks,id } from './test-support/books-database.mjs';
import { bookLayoutSnapshot } from './test-support/book-layout-probe.mjs';

const root=fileURLToPath(new URL('..',import.meta.url));
const output=path.join(root,'outputs','books-browser');fs.mkdirSync(output,{recursive:true});
const temporary=path.join(root,'src','app','book-test-fixture');
if(fs.existsSync(temporary))throw new Error('Refusing to overwrite an existing test route.');
fs.mkdirSync(temporary);fs.copyFileSync(path.join(root,'scripts','test-support','books-workbench.tsx.fixture'),path.join(temporary,'page.tsx'));
const db=await booksDatabase();
const scalar=async(sql,args=[])=>{const row=(await db.query(sql,args)).rows[0];return row ? Object.values(row)[0] : null;};
let failNext=false,missingBookApi=false;const calls=[];
const party=[{id:'ryl',name:'Rylas',kind:'player',locationName:'Calostrynn'},{id:'mage',name:'Mage',kind:'player',locationName:'Calostrynn'}];
let portrait=null,travelRequest,turnRevision=0;
let battleHealth=[20,20],battleHistory=null;
const encounter=()=>({
  battle:{id:'encounter',status:'active',gridWidth:8,gridHeight:8,roundNumber:1,turnRevision,activeCharacterId:turnRevision?'mage':'ryl',rosterOrder:turnRevision?['mage','ryl']:['ryl','mage'],undoId:battleHistory?'last-action':undefined,undoLabel:battleHistory?.label},
  characters:party,combatants:party.map((entry,index)=>({id:`token-${entry.id}`,characterId:entry.id,battleId:'encounter',initiative:20-index,currentHp:battleHealth[index],x:index,y:0}))
});
const fixture=http.createServer(async(request,response)=>{
  response.setHeader('Content-Type','application/json');
  try{
    const chunks=[];for await(const chunk of request)chunks.push(chunk);
    const args=JSON.parse(Buffer.concat(chunks).toString() || '{}');const name=request.url.split('/').at(-1);calls.push(name);
    let data;
    if(name==='get_discovered_cities')data=await scalar('select public.get_discovered_cities($1)',[args.p_session_token]);
    else if(name==='save_library_book'){
      if(missingBookApi){missingBookApi=false;throw Object.assign(new Error('Book API missing'),{code:'PGRST202'});}
      if(failNext){failNext=false;throw new Error('Simulated connection interruption. Your draft was not saved.');}
      data=await scalar('select public.save_library_book($1,$2,$3,$4::jsonb)',[args.p_session_token,args.p_product_id,args.p_vendor_id,JSON.stringify(args.p_patch)]);
    }else if(name==='travel_campaign_party'){
      travelRequest=args;data=args.p_character_ids.length;
    }else if(name==='save_character_portrait'){
      portrait=args.p_image;
      if(portrait){const meta=await sharp(Buffer.from(portrait,'base64')).metadata();assert.deepEqual([meta.width,meta.height,meta.format],[384,384,'webp']);}
      data={...party[0],portraitRevision:portrait?'fixture-version':null};
    }else if(name==='get_character_portrait')data=portrait;
    else if(name==='get_battle_room')data=encounter();
    else if(name==='advance_battle_turn'){
      assert.equal(args.p_expected_revision,turnRevision);assert.equal(args.p_expected_character_id,'ryl');
      turnRevision++;data=encounter();
    }else if(name==='adjust_battle_resources'){
      battleHistory={health:battleHealth,label:args.p_mode==='reset'?'Reset Health & Mana':'Mass Adjustments'};
      if(args.p_mode==='reset')battleHealth=[100,100];
      else {
        assert.deepEqual(args.p_character_ids,['ryl']);assert.equal(args.p_health,-6);
        battleHealth=[battleHealth[0]+args.p_health,battleHealth[1]];
      }
      data=encounter();
    }else if(name==='undo_battle_action'){
      assert.equal(args.p_action_id,'last-action');battleHealth=battleHistory.health;battleHistory=null;data=encounter();
    }else throw new Error(`Unknown test RPC: ${name}`);
    response.end(JSON.stringify(data));
    }catch(error){response.statusCode=400;response.end(JSON.stringify({message:error.message,code:error.code ?? 'P0001'}));}
});
await new Promise(r=>fixture.listen(0,'127.0.0.1',r));
const free=http.createServer();await new Promise(r=>free.listen(0,'127.0.0.1',r));const port=free.address().port;await new Promise(r=>free.close(r));
const base=`http://127.0.0.1:${port}`;
const child=spawn(process.execPath,[path.join(root,'node_modules','next','dist','bin','next'),'dev','--webpack','--hostname','127.0.0.1','--port',String(port)],{cwd:root,windowsHide:true,env:{...process.env,NEXT_TELEMETRY_DISABLED:'1',NEXT_PUBLIC_SUPABASE_URL:`http://127.0.0.1:${fixture.address().port}`,NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY:'book-test-key'},stdio:['ignore','pipe','pipe']});
let logs='';child.stdout.on('data',c=>{logs+=c;});child.stderr.on('data',c=>{logs+=c;});
let browser,page;const checks=[],errors=[];
async function wait(check,label,timeout=60000){const until=Date.now()+timeout;while(Date.now()<until){if(await check())return;await new Promise(r=>setTimeout(r,100));}throw new Error(`Timed out: ${label}`);}
async function check(label,fn){await fn();checks.push(label);console.log(`PASS ${label}`);}
async function readerReady(){await page.locator('.book-reader[aria-busy=false]').waitFor();}
async function choose(index){await page.getByLabel('Fixture book',{exact:true}).selectOption(String(index));await readerReady();}
function sameLayout(actual,expected,label){
  fs.writeFileSync(path.join(output,'layout-actual.json'),JSON.stringify(actual));fs.writeFileSync(path.join(output,'layout-expected.json'),JSON.stringify(expected));
  for(const key of ['width','height','step'])assert(Math.abs(actual[key]-expected[key])<.1,`${label}: ${key}`);
  assert.equal(actual.columns.length,expected.columns.length,`${label}: page count`);
  for(let column=0;column<actual.columns.length;column++){
    const a=actual.columns[column],b=expected.columns[column];assert.equal(a.text,b.text,`${label}: page ${column+1} text`);assert.equal(a.glyphs.length,b.glyphs.length);
    for(let index=0;index<a.glyphs.length;index++){
      assert.equal(a.glyphs[index].text,b.glyphs[index].text);
      for(const key of ['x','y','width','height'])assert(Math.abs(a.glyphs[index][key]-b.glyphs[index][key])<.2,`${label}: page ${column+1}, glyph ${index}, ${key}: ${a.glyphs[index][key]} vs ${b.glyphs[index][key]}`);
    }
  }
}
async function allText(){
  await page.evaluate(()=>document.fonts.ready);
  const bySource=new Map(),snapshots=new Map(),visited=new Set();
  const trace=[];
  for(let turn=0;turn<300;turn++){
    const pages=[];
    for(const body of await page.locator('.book-read-body').all()){
      const {source,column}=await body.evaluate(node=>({source:Number(node.closest('[data-source-page]').dataset.sourcePage),column:Number(node.dataset.visibleColumn)}));
      if(!snapshots.has(source))snapshots.set(source,await body.evaluate(bookLayoutSnapshot));
      const snapshot=snapshots.get(source),leaf=snapshot.columns[column];assert(leaf,`Missing column ${column}`);
      assert(leaf.glyphs.every(g=>g.x>=-1 && g.y>=-snapshot.inkGutter && g.x+g.width<=snapshot.width+1 && g.y+g.height<=snapshot.height+snapshot.inkGutter),`Native column ${column} exceeds its visible ink area`);
      assert(!visited.has(`${source}:${column}`),'duplicated reading column');visited.add(`${source}:${column}`);
      pages.push({source,text:leaf.text});
    }
    trace.push({pages,label:await page.locator('.book-pagination > span').textContent(),size:await page.locator('.book-read-body').count() ? await page.locator('.book-read-body').first().boundingBox() : null});
    for(const entry of pages)bySource.set(entry.source,(bySource.get(entry.source) ?? '')+entry.text);
    if(await page.getByLabel('Next spread',{exact:true}).isDisabled())break;
    const label=await page.locator('.book-pagination > span').textContent();
    await page.getByLabel('Next spread',{exact:true}).click();
    await wait(async()=>await page.locator('.book-pagination > span').textContent()!==label,'page turn');
  }
  fs.writeFileSync(path.join(output,'page-trace.json'),JSON.stringify(trace,null,2));
  return bySource;
}
try{
  await wait(async()=>{try{return(await fetch(`${base}/book-test-fixture`,{signal:AbortSignal.timeout(3000)})).ok;}catch{return false;}},'Next book test route',120000);
  browser=await chromium.launch({headless:true,...(process.platform==='win32' ? {channel:'msedge'} : {})});
  const context=await browser.newContext({viewport:{width:1280,height:1000}});await context.addCookies([{name:'arta_campaign_session',value:'dm',url:base}]);
  page=await context.newPage();page.on('pageerror',error=>errors.push(error.message));
  await page.goto(`${base}/book-test-fixture`);await readerReady();
  await check('legacy books render exact words in order and opening the editor performs no save',async()=>{
    for(const [index,book]of legacyBooks.entries()){
      await choose(index);const before=await scalar('select document_pages from public.market_products where id=$1',[id(100+index)]);
      const text=await allText();
      for(const [source,original]of book.pages.entries())if(original.trim())assert.equal(text.get(source),original.replace(/\r\n/g,'\n'),`${book.name}: page ${source+1}`);
      const writes=calls.filter(name=>name==='save_library_book').length;
      await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.getByRole('textbox',{name:'Page 1 text',exact:true}).waitFor();
      assert.equal(calls.filter(name=>name==='save_library_book').length,writes);
      assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(100+index)]),before);
    }
  });
  await check('blank leaves have no filler or numbering; back cover is decorative and distinct',async()=>{
    await choose(1);await page.getByLabel('Next spread',{exact:true}).click();
    const blank=page.locator('.book-page[data-source-page="1"]');assert.equal((await blank.innerText()).trim(),'');
    assert.equal(await blank.locator('.book-page-number').count(),0);
    const texts=await allText();assert(texts.get(2).includes('Blank page.'));
    const back=page.getByLabel('Back cover',{exact:true});assert.equal(await back.innerText(),'');assert(await back.evaluate(node=>getComputedStyle(node).backgroundImage!=='none'));
  });
  await check('selected text supports bold italic underline, headings, centering, keyboard shortcuts and undo/redo',async()=>{
    await choose(0);await page.getByRole('button',{name:'Edit Book',exact:true}).click();const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});await editor.click();await editor.press('Control+a');await editor.press('Control+b');await editor.press('Control+i');await editor.press('Control+u');
    await page.getByLabel('Page 1 text style',{exact:true}).selectOption('1');await page.getByRole('button',{name:'Align center',exact:true}).click();
    assert.equal(await editor.locator('h1 strong em u,h1 u em strong,h1 strong u em,h1 em strong u,h1 em u strong,h1 u strong em').count(),1);
    assert.equal(await editor.locator('h1').evaluate(node=>getComputedStyle(node).textAlign),'center');
    assert.equal(await page.getByRole('button',{name:'Bold',exact:true}).getAttribute('aria-pressed'),'true');
    await editor.press('Control+End');await editor.press('Z');await page.getByRole('button',{name:'Undo',exact:true}).click();assert.equal((await editor.innerText()).includes('Z'),false);await page.getByRole('button',{name:'Redo',exact:true}).click();assert((await editor.innerText()).includes('Z'));await page.getByRole('button',{name:'Undo',exact:true}).click();
    await page.getByLabel('Page 1 text style',{exact:true}).selectOption('1');await page.getByRole('button',{name:'Align center',exact:true}).click();
    await page.getByRole('button',{name:'Forest cover',exact:true}).click();await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    assert.equal(await page.locator('.book-read-body h1').evaluate(node=>getComputedStyle(node).textAlign),'center');
    assert.equal(await page.getByLabel('Front cover',{exact:true}).evaluate(node=>getComputedStyle(node).getPropertyValue('--book-cover-color').trim()),'#294837');
    await page.reload();await readerReady();assert.equal(await page.locator('.book-read-body strong').count(),1);
    await page.screenshot({path:path.join(output,'desktop.png'),fullPage:true});
  });
  await check('Enter matches wrapping and a second Enter retains one blank line in the reader',async()=>{
    await choose(1);await page.getByRole('button',{name:'Edit Book',exact:true}).click();
    const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});await editor.click();
    await editor.press('Control+a');
    await editor.pressSequentially('The words in this paragraph should wrap naturally across the page without needing extra spaces or a manual line break.');
    await page.getByLabel('Page 1 line spacing',{exact:true}).selectOption('1.18');
    await editor.press('Control+End');
    await editor.press('Enter');await editor.pressSequentially('New paragraph');
    await editor.press('Enter');await editor.press('Enter');await editor.pressSequentially('After blank line');
    const measure=node=>{
      const blocks=[...node.querySelectorAll('p')];
      const lineTops=block=>{
        const range=document.createRange();range.selectNodeContents(block);
        return [...range.getClientRects()].filter(rect=>rect.width>0).map(rect=>rect.top);
      };
      const wrapped=lineTops(blocks[0]);
      const top=lineTops(blocks[1])[0],afterBlank=lineTops(blocks[3])[0];
      return {wrapped:wrapped.length, natural:wrapped[1]-wrapped[0], enter:top-wrapped.at(-1), blank:(afterBlank-top)/2,
        spacings:blocks.map(p=>p.dataset.bookSpacing),paragraphs:blocks.map(p=>p.textContent)};
    };
    const drafting=await editor.evaluate(measure);
    assert(drafting.wrapped>=2);
    assert.deepEqual(drafting.spacings,['1.18','1.18','1.18','1.18']);
    assert.equal(drafting.paragraphs[2],'');
    assert(Math.abs(drafting.natural-drafting.enter)<.15,JSON.stringify(drafting));
    assert(Math.abs(drafting.natural-drafting.blank)<.15,JSON.stringify(drafting));
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    const reading=await page.locator('.book-read-body').first().evaluate(measure);
    assert.deepEqual(reading.paragraphs,drafting.paragraphs);
    assert.deepEqual(reading.spacings,drafting.spacings);
    assert.equal(reading.wrapped,drafting.wrapped);
    for(const key of ['natural','enter','blank'])assert(Math.abs(reading[key]-drafting[key])<.15,key);
  });
  await check('lists follow standard Enter behavior and survive saving and reopening',async()=>{
    await choose(0);
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.getByRole('button',{name:'Add Page',exact:true}).click();
    const section=page.locator('.book-editor-page').last();const editor=section.getByRole('textbox');await editor.click();await section.getByRole('button',{name:'Bullet list',exact:true}).click();await editor.pressSequentially('First entry');await editor.press('Enter');await editor.pressSequentially('Second entry');await editor.press('Enter');await editor.press('Enter');
    assert.equal(await editor.locator('ul li').count(),2);
    await section.getByRole('button',{name:'Numbered list',exact:true}).click();await editor.pressSequentially('Ordered entry');
    assert.equal(await editor.locator('ol li').count(),1);
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();await page.getByLabel('Next spread',{exact:true}).click();
    assert.equal(await page.locator('.book-read-body ul li').count(),2);assert.equal(await page.locator('.book-read-body ol li').count(),1);
    await page.reload();await readerReady();await page.getByRole('button',{name:'Edit Book',exact:true}).click();assert.equal(await page.locator('.book-editor-content ul li').count(),2);
  });
  await check('failed saves retain drafts, retry works, and cover-only edits preserve all text',async()=>{
    const original=await scalar('select document_pages from public.market_products where id=$1',[id(100)]);
    await page.getByRole('button',{name:'Burgundy cover',exact:true}).click();failNext=true;await page.getByRole('button',{name:'Save Book',exact:true}).click();
    await page.getByRole('status').filter({hasText:'interruption'}).waitFor();assert.equal(await page.locator('.book-editor').count(),1);
    page.once('dialog',dialog=>dialog.accept());await page.reload();await readerReady();
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.getByRole('button',{name:'Restore Draft',exact:true}).click();
    assert.equal(await page.getByRole('button',{name:'Burgundy cover',exact:true}).getAttribute('aria-pressed'),'true');
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(100)]),original);
  });
  await check('clear formatting affects the selected text and custom light covers retain readable contrast',async()=>{
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});
    const original=await editor.innerText();await editor.click();
    await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
    const word=await editor.evaluate(node=>{const walker=document.createTreeWalker(node,NodeFilter.SHOW_TEXT);const text=walker.nextNode();const range=document.createRange();range.setStart(text,0);range.setEnd(text,2);const r=range.getBoundingClientRect();return{x:r.x,y:r.y,width:r.width,height:r.height};});
    await page.mouse.move(word.x+.1,word.y+word.height/2);await page.mouse.down();await page.mouse.move(word.x+word.width-.1,word.y+word.height/2,{steps:6});await page.mouse.up();
    const selection=await editor.evaluate(node=>({ text:getSelection()?.toString(),active:document.activeElement?.outerHTML.slice(0,180),range:node.editor?.state.selection.toJSON(),anchor:getSelection()?.anchorOffset,head:getSelection()?.focusOffset }));
    assert.equal(selection.text,'A ',JSON.stringify(selection));
    await page.locator('.book-editor-page').first().getByRole('button',{name:'Clear formatting',exact:true}).click();
    assert.equal(await editor.innerText(),original);assert((await editor.locator('strong').allTextContents()).join('').length>0);assert(!(await editor.locator('strong').allTextContents()).join('').startsWith('A '));
    await page.getByLabel('Custom cover color',{exact:true}).fill('#f0efe8');await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    assert.equal(await page.getByLabel('Front cover',{exact:true}).evaluate(node=>getComputedStyle(node).color),'rgb(33, 21, 11)');
    await allText();assert.equal(await page.getByLabel('Back cover',{exact:true}).evaluate(node=>getComputedStyle(node).getPropertyValue('--book-cover-color').trim()),'#f0efe8');
  });
  await check('legacy Unicode and CRLF paragraphs survive real editor formatting and save',async()=>{
    await choose(2);const original=await scalar('select document_pages from public.market_products where id=$1',[id(102)]);
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});
    await editor.click();await editor.press('Control+a');await page.locator('.book-editor-page').first().getByRole('button',{name:'Bold',exact:true}).click();
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(102)]),original);
    assert.equal(await page.evaluate(()=>Boolean(window.hacked)),false);
  });
  await check('a deployment without the matching book SQL cannot reach an old writer or change content',async()=>{
    await choose(0);await page.getByRole('button',{name:'Edit Book',exact:true}).click();
    const original=await scalar('select to_jsonb(p) from public.market_products p where id=$1',[id(100)]);
    await page.getByRole('button',{name:'Black cover',exact:true}).click();missingBookApi=true;
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await page.getByRole('status').filter({hasText:'latest database update'}).waitFor();
    assert.deepEqual(await scalar('select to_jsonb(p) from public.market_products p where id=$1',[id(100)]),original);
    assert.equal(calls.filter(name=>name==='update_market_product').length,0);
    assert.equal(await page.locator('.book-editor').count(),1);
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
  });
  await check('formatted long pages paginate to measured bounds without losing Unicode or words',async()=>{
    await choose(3);const count=Number(await page.locator('.book-reader').getAttribute('data-rendered-pages'));assert(count>1);
    const text=await allText();assert.equal(text.get(0),legacyBooks[3].pages[0]);
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});
    await editor.click();await editor.press('Control+a');await page.getByRole('button',{name:'Bold',exact:true}).click();await editor.press('Control+Home');
    await page.getByLabel('Page 1 text style',{exact:true}).selectOption('1');await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    const formatted=await allText();assert.equal(formatted.get(0).replace(/\s/g,''),legacyBooks[3].pages[0].replace(/\s/g,''));
    assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(103)]),legacyBooks[3].pages);
    await choose(5);const long=await allText();assert.equal(long.get(0),legacyBooks[5].pages[0]);
    assert.equal(await page.evaluate(()=>Boolean(window.hacked)),false);
  });
  await check('five font sizes keep the original default, selection, inheritance and save/reload behavior',async()=>{
    await choose(4);assert.equal(await page.locator('.book-read-body p').first().evaluate(node=>getComputedStyle(node).fontSize),'16px');
    await choose(0);await page.getByRole('button',{name:'Edit Book',exact:true}).click();
    const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});const size=page.getByLabel('Page 1 font size',{exact:true});
    const original=await editor.innerText();await editor.click();await editor.press('Control+a');await page.getByLabel('Page 1 text style',{exact:true}).selectOption('0');
    assert.deepEqual(await size.locator('option').allTextContents(),['1','2','3','4','5']);
    for(const [option,pixels]of [[1,12],[2,14],[3,16],[4,18],[5,20]]){
      await size.selectOption(String(option));
      assert.equal(await size.inputValue(),String(option));
      assert.equal(await editor.locator(option===3 ? 'p' : `[data-book-size="${option}"]`).first().evaluate(node=>parseFloat(getComputedStyle(node).fontSize)),pixels);
      assert.equal(await editor.innerText(),original);
    }
    const spacing=page.getByLabel('Page 1 line spacing',{exact:true});
    assert.deepEqual(await spacing.locator('option').allTextContents(),['1','2','3','4','5']);
    assert.equal(await spacing.inputValue(),'1.72');
    for(const ratio of ['1.00','1.18','1.36','1.54','1.72']){
      await spacing.selectOption(ratio);
      assert.equal(await size.inputValue(),'5');
      assert.equal(await editor.locator(`p[data-book-spacing="${ratio}"]`).first().evaluate(el=>Math.round(parseFloat(getComputedStyle(el).lineHeight)*100)/100),Math.round(16*Number(ratio)*100)/100);
    }
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    assert.equal(await page.locator('.book-read-body [data-book-size="5"]').first().evaluate(node=>getComputedStyle(node).fontSize),'20px');
    await page.locator('.book-read-body p[data-book-spacing="1.72"]').first().waitFor();
    await page.reload();await readerReady();await page.getByRole('button',{name:'Edit Book',exact:true}).click();
    const word=await editor.evaluate(node=>{const walker=document.createTreeWalker(node,NodeFilter.SHOW_TEXT);const text=walker.nextNode();const range=document.createRange();range.setStart(text,0);range.setEnd(text,2);const r=range.getBoundingClientRect();return{x:r.x,y:r.y,width:r.width,height:r.height};});
    await page.mouse.move(word.x+.1,word.y+word.height/2);await page.mouse.down();await page.mouse.move(word.x+word.width-.1,word.y+word.height/2,{steps:6});await page.mouse.up();
    assert.equal(await page.evaluate(()=>getSelection().toString()),original.slice(0,2));
    await size.selectOption('1');assert.equal(await editor.locator('[data-book-size="1"]').textContent(),original.slice(0,2));
    assert((await editor.locator('[data-book-size="5"]').allTextContents()).join('').length>2);
    await editor.press('Control+Home');await editor.press('ArrowRight');await editor.press('Q');
    assert((await editor.locator('[data-book-size="1"]').allTextContents()).join('').includes('Q'));
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    assert.equal(await page.locator('.book-read-body [data-book-size="1"]').first().evaluate(node=>getComputedStyle(node).fontSize),'12px');
    assert.equal(await page.locator('.book-read-body [data-book-size="5"]').first().evaluate(node=>getComputedStyle(node).fontSize),'20px');
    await page.screenshot({path:path.join(output,'mixed-font-sizes.png'),fullPage:true});
  });
  await check('size and spacing paginate by measured space without losing text',async()=>{
    await choose(3);let small;
    for(const option of [1,5]){
      await page.getByRole('button',{name:'Edit Book',exact:true}).click();const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});
      await editor.click();await editor.press('Control+a');await page.getByLabel('Page 1 text style',{exact:true}).selectOption('0');await page.getByLabel('Page 1 font size',{exact:true}).selectOption(String(option));
      await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
      const count=Number(await page.locator('.book-reader').getAttribute('data-rendered-pages'));
      const contents=await allText();assert.equal(contents.get(0).replace(/\s/g,''),legacyBooks[3].pages[0].replace(/\s/g,''));
      if(option===1)small=count;else assert(count>small,`Size 5 (${count}) should need more pages than Size 1 (${small})`);
      assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(103)]),legacyBooks[3].pages);
    }
    let compact;
    for(const option of [1,5]){
      await page.getByRole('button',{name:'Edit Book',exact:true}).click();
      const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});
      await editor.click();await editor.press('Control+a');
      await page.getByLabel('Page 1 line spacing',{exact:true}).selectOption(option===1 ? '1.00' : '1.72');
      await page.locator('.book-writing-strip[aria-busy=false]').waitFor();
      const editedPages=Number(await page.locator('.book-writing-strip').first().getAttribute('data-rendered-pages'));
      await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
      const readPages=Number(await page.locator('.book-reader').getAttribute('data-rendered-pages'));
      assert.equal(readPages,editedPages);
      if(option===1)compact=readPages;else assert(readPages>compact,'Relaxed spacing should need more pages.');
      assert.equal((await allText()).get(0).replace(/\s/g,''),legacyBooks[3].pages[0].replace(/\s/g,''));
    }
    await page.setViewportSize({width:320,height:844});await choose(3);await page.evaluate(()=>new Promise(resolve=>setTimeout(resolve,150)));await allText();
    await page.setViewportSize({width:1280,height:1000});
  });
  await check('long-book typing across boundaries keeps cursor and undo, and every saved glyph matches the editor',async()=>{
    await page.setViewportSize({width:1280,height:1000});await choose(3);await page.getByRole('button',{name:'Edit Book',exact:true}).click();
    const editor=page.getByRole('textbox',{name:'Page 1 text',exact:true});await page.locator('.book-writing-strip[aria-busy=false]').waitFor();
    const before=await editor.evaluate(bookLayoutSnapshot);await editor.press('Control+End');await editor.pressSequentially(' Boundary writing.',{delay:5});
    const typed=await editor.evaluate(bookLayoutSnapshot);assert(typed.columns.map(c=>c.text).join('').endsWith(' Boundary writing.'));
    assert(await editor.evaluate(node=>node.contains(getSelection()?.focusNode)),'typing lost the editor selection');
    assert(await editor.evaluate(node=>{const selection=getSelection();const range=selection.getRangeAt(0);const caret=range.getBoundingClientRect(),viewport=node.closest('.book-canvas-viewport').getBoundingClientRect();return caret.right>=viewport.left-1 && caret.left<=viewport.right+1;}),'caret is outside the horizontal editing window');
    await editor.press('Control+z');assert.equal((await editor.evaluate(bookLayoutSnapshot)).columns.map(c=>c.text).join(''),before.columns.map(c=>c.text).join(''));
    await editor.press('Control+Shift+z');const expected=await editor.evaluate(bookLayoutSnapshot);sameLayout(expected,typed,'redo');
    await page.screenshot({path:path.join(output,'wysiwyg-editor-long.png'),fullPage:true});
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,'reader after save');
    await page.screenshot({path:path.join(output,'wysiwyg-reader-long.png'),fullPage:true});
    const count=await page.locator('.book-reader').getAttribute('data-rendered-pages');
    for(const width of [390,320]){
      await page.setViewportSize({width,height:844});await page.evaluate(()=>new Promise(r=>setTimeout(r,120)));
      assert.equal(await page.locator('.book-reader').getAttribute('data-rendered-pages'),count);
      sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,`reader ${width}`);
    }
    await page.getByRole('button',{name:'Actual page size',exact:true}).click();
    sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,'actual-size reader');
    await page.getByRole('button',{name:'Pan to next pages',exact:true}).click();
    await wait(async()=>await page.locator('.book-canvas-viewport').evaluate(node=>node.scrollLeft>0),'actual-size panning');
    await page.getByRole('button',{name:'Fit pages',exact:true}).click();
    sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,'fit-size reader');
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.locator('.book-writing-strip[aria-busy=false]').waitFor();
    sameLayout(await editor.evaluate(bookLayoutSnapshot),expected,'reopened mobile editor');
    await page.setViewportSize({width:1280,height:1000});
  });
  await check('headings, mixed sizes, lists and hard breaks share exact native page and line breaks',async()=>{
    await choose(4);const before=await scalar('select document_pages from public.market_products where id=$1',[id(104)]);
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();const section=page.locator('.book-editor-page').first(),editor=section.getByRole('textbox');
    await editor.click();await editor.press('Control+a');await page.keyboard.insertText('The Field Notes');
    await section.getByLabel('Page 1 text style',{exact:true}).selectOption('1');await section.getByRole('button',{name:'Align center',exact:true}).click();
    await editor.press('Control+End');await editor.press('Enter');await section.getByLabel('Page 1 text style',{exact:true}).selectOption('0');await section.getByRole('button',{name:'Align left',exact:true}).click();
    await section.getByRole('button',{name:'Bullet list',exact:true}).click();
    for(let i=0;i<8;i++){
      await section.getByLabel('Page 1 font size',{exact:true}).selectOption(String(i%5+1));
      await page.keyboard.insertText(`Entry ${i+1}: ${'The winding road, a quiet warning, and a promise kept. '.repeat(5)}`);
      if(i<7)await editor.press('Enter');
    }
    await editor.press('Enter');await editor.press('Enter');await section.getByRole('button',{name:'Numbered list',exact:true}).click();
    await page.keyboard.insertText('A numbered conclusion.');await editor.press('Enter');await page.keyboard.insertText('A second conclusion.');await editor.press('Enter');await editor.press('Enter');
    await section.getByRole('button',{name:'Align right',exact:true}).click();await page.keyboard.insertText('Last paragraph');await editor.press('Shift+Enter');await page.keyboard.insertText('An intentional hard break.');
    await page.locator('.book-writing-strip[aria-busy=false]').first().waitFor();const expected=await editor.evaluate(bookLayoutSnapshot);assert(expected.columns.length>2);
    await section.locator('.book-canvas-viewport').evaluate(node=>{node.scrollLeft=0;});
    await page.screenshot({path:path.join(output,'wysiwyg-editor-rich.png'),fullPage:true});
    await page.getByRole('button',{name:'Save Book',exact:true}).click();await readerReady();
    sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,'formatted reader');
    await page.screenshot({path:path.join(output,'wysiwyg-reader-rich.png'),fullPage:true});
    const text=await allText();assert.equal(text.get(0),expected.columns.map(c=>c.text).join(''));
    const after=await scalar('select document_pages from public.market_products where id=$1',[id(104)]);assert.deepEqual(after.slice(1),before.slice(1));
    await page.reload();await readerReady();await choose(4);sameLayout(await page.locator('.book-read-body').first().evaluate(bookLayoutSnapshot),expected,'formatted reload');
    await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.locator('.book-writing-strip[aria-busy=false]').first().waitFor();sameLayout(await page.locator('.book-editor-content').first().evaluate(bookLayoutSnapshot),expected,'formatted reopened editor');
  });
  await check('mobile pages and formatting controls fit 390 and 320 pixels without clipping',async()=>{
    for(const width of [390,320]){
      await page.setViewportSize({width,height:844});await choose(0);
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
      await page.screenshot({path:path.join(output,`mobile-${width}.png`),fullPage:true});
      await page.getByRole('button',{name:'Edit Book',exact:true}).click();await page.locator('.book-format-toolbar').first().waitFor();
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
      await page.screenshot({path:path.join(output,`mobile-editor-${width}.png`),fullPage:true});
    }
  });
  await check('desktop and mobile party travel, portrait replacement controls, and rarity shine',async()=>{
    await page.getByRole('button',{name:'Party fixture'}).click();
    const legendary=page.locator('.rarity-legendary'),ascendant=page.locator('.rarity-ascendant');
    const animation=node=>{const style=getComputedStyle(node,'::before');return [style.animationName,style.animationDuration,style.backgroundImage];};
    const gold=await legendary.evaluate(animation),red=await ascendant.evaluate(animation);
    assert.deepEqual(red.slice(0,2),gold.slice(0,2));assert.equal(red[0],'legendary-shimmer');
    assert.notEqual(red[2],gold[2]);
    const elapsed=node=>node.getAnimations({subtree:true}).find(motion=>motion.animationName==='legendary-shimmer')?.currentTime;
    const start=await ascendant.evaluate(elapsed);
    assert.equal(typeof start,'number');
    await wait(async()=>(await ascendant.evaluate(elapsed))>start+200,'Ascendant shine advances on an inventory slot');
    const frame=(node,millis)=>{
      const shine=node.getAnimations({subtree:true}).find(motion=>motion.animationName==='legendary-shimmer');
      shine.pause();shine.currentTime=millis;
      return getComputedStyle(node,'::before').backgroundPosition;
    };
    const firstPosition=await ascendant.evaluate(frame,0);
    const firstFrame=await ascendant.screenshot({path:path.join(output,'ascendant-shine-start.png')});
    const peakPosition=await ascendant.evaluate(frame,4275);
    const peakFrame=await ascendant.screenshot({path:path.join(output,'ascendant-shine-peak.png')});
    assert.notEqual(firstPosition,peakPosition);
    assert(!firstFrame.equals(peakFrame),'Ascendant shimmer must visibly change rendered pixels');
    await page.emulateMedia({reducedMotion:'reduce'});assert.equal((await ascendant.evaluate(animation))[0],'none');
    await page.emulateMedia({reducedMotion:'no-preference'});
    const width=1280,height=1024,channels=3;
    const image=await sharp(randomBytes(width*height*channels),{raw:{width,height,channels}}).png().toBuffer();
    assert(image.length>3*1024*1024,'portrait exceeds the original upload limit');
    await page.getByRole('button',{name:'Change Profile Picture'}).click();
    const dialog=page.getByRole('dialog');
    await dialog.locator('input[type=file]').setInputFiles({name:'portrait.png',mimeType:'image/png',buffer:image});
    await dialog.getByAltText('Portrait preview').waitFor();
    const [upload]=await Promise.all([
      page.waitForResponse(response=>response.request().method()==='POST'&&response.url().endsWith('/portrait')),
      dialog.getByRole('button',{name:'Save portrait'}).click()
    ]);
    // The real API still rejects files over 3 MB.
    assert(upload.ok(),`oversized portrait was rejected: ${await upload.text()}`);
    const avatar=page.locator('[data-test-avatar] img');await avatar.waitFor();
    await wait(()=>avatar.evaluate(node=>node.complete&&node.naturalWidth===384),'returned optimized portrait');
    await page.getByRole('button',{name:'Change Profile Picture'}).click();
    await dialog.getByRole('button',{name:'Remove portrait'}).click();
    await avatar.waitFor({state:'detached'});
    await page.getByRole('button',{name:'Party Travel'}).click();
    await dialog.getByRole('checkbox',{name:/Mage/}).uncheck();
    await dialog.getByRole('combobox').selectOption('velmora');
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    assert.equal(await dialog.getByText('1 selected').count(),1);
    await page.screenshot({path:path.join(output,'party-travel-mobile.png'),fullPage:true});
    await dialog.getByRole('button',{name:'Confirm Travel'}).click();
    await dialog.waitFor({state:'hidden'});
    assert.equal(travelRequest.p_destination_key,'velmora');assert.deepEqual(travelRequest.p_character_ids,['ryl']);
  });
  await check('DM controls precede the roster and Next Turn moves the active participant to the top',async()=>{
    await page.setViewportSize({width:1280,height:1000});
    await page.goto(`${base}/book-test-fixture`);await page.getByRole('button',{name:'Battle fixture'}).click();
    const controls=page.getByRole('heading',{name:/DM Controls/}),roster=page.getByRole('heading',{name:'Encounter Roster'});
    await controls.waitFor();await roster.waitFor();
    assert((await controls.boundingBox()).y < (await roster.boundingBox()).y);
    await page.getByText("Round 1 · Rylas's turn").waitFor();
    await page.getByRole('button',{name:'Next Turn'}).click();
    await page.getByText("Round 1 · Mage's turn").waitFor();
    assert.equal(turnRevision,1);
    assert.equal(await page.locator('[data-token-id="token-mage"]').getAttribute('aria-current'),'step');
    assert.equal(await page.locator('[data-token-id="token-ryl"]').getAttribute('aria-current'),null);
    await page.screenshot({path:path.join(output,'rotating-encounter-desktop.png'),fullPage:true});
  });
  await check('mobile mass adjustment has two steps and reset requires confirmation; both can be undone',async()=>{
    await page.setViewportSize({width:390,height:844});
    const dialog=page.getByRole('dialog');
    const undo=page.getByRole('button',{name:'Undo last combat action'});
    await page.getByRole('button',{name:'Mass Adjustments'}).click();
    await dialog.getByRole('checkbox',{name:/Rylas/}).check();
    await dialog.getByRole('button',{name:'Next'}).click();
    await dialog.getByRole('button',{name:'Decrease'}).click();
    await dialog.getByRole('spinbutton',{name:'Health'}).fill('6');
    await dialog.getByText(/20 → 14 HP/).waitFor();
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    await page.screenshot({path:path.join(output,'battle-adjustments-mobile.png'),fullPage:true});
    await dialog.getByRole('button',{name:'Apply to 1'}).click();
    await dialog.waitFor({state:'hidden'});assert.deepEqual(battleHealth,[14,20]);
    await undo.click();await page.getByText('Last action undone.').waitFor();assert.deepEqual(battleHealth,[20,20]);
    await page.getByRole('button',{name:'Reset Health & Mana'}).click();
    await dialog.getByText(/including enemies and downed characters/).waitFor();
    assert.deepEqual(battleHealth,[20,20]);
    await dialog.getByRole('button',{name:'Reset everyone'}).click();
    await dialog.waitFor({state:'hidden'});assert.deepEqual(battleHealth,[100,100]);
    await undo.click();await page.getByText('Last action undone.').waitFor();assert.deepEqual(battleHealth,[20,20]);
  });
  assert.deepEqual(errors,[]);console.log(`Browser checks passed: ${checks.length}. Isolated test data only.`);
}catch(error){if(page){await page.screenshot({path:path.join(output,'failure.png'),fullPage:true}).catch(()=>{});fs.writeFileSync(path.join(output,'failure.html'),await page.content());}throw error;}
finally{
  fs.writeFileSync(path.join(output,'next.log'),logs);fs.writeFileSync(path.join(output,'results.json'),JSON.stringify({checks,errors},null,2));
  if(browser)await browser.close();
  if(process.platform==='win32'&&child.pid)await new Promise(resolve=>{const stop=spawn('taskkill',['/pid',String(child.pid),'/T','/F'],{windowsHide:true});stop.on('exit',resolve);stop.on('error',resolve);});else child.kill('SIGTERM');
  fixture.closeAllConnections();await new Promise(r=>fixture.close(r));await db.close();
  fs.unlinkSync(path.join(temporary,'page.tsx'));fs.rmdirSync(temporary);
  const generated=path.resolve(root,'.next','dev','types');
  if(!generated.startsWith(path.resolve(root,'.next')+path.sep))throw new Error('Unsafe generated-types cleanup path.');
  fs.rmSync(generated,{recursive:true,force:true});
}
