import assert from 'node:assert/strict';
import fs from 'node:fs';
import { test } from 'node:test';
import ts from 'typescript';
import { booksDatabase,legacyBooks,id,bookSql } from './test-support/books-database.mjs';
const text=fs.readFileSync(new URL('../src/features/books/content.ts',import.meta.url),'utf8');
const model=await import(`data:text/javascript;base64,${Buffer.from(ts.transpileModule(text,{ compilerOptions: { module: ts.ModuleKind.ESNext,target: ts.ScriptTarget.ES2022 } }).outputText).toString('base64')}`);
const db=await booksDatabase();
const scalar=async(sql,args=[]) => Object.values((await db.query(sql,args)).rows[0])[0];
const save=async(bookId,book,version=0,token='dm',extra={}) => db.query('select public.update_market_product($1,$2,$3::jsonb)',[token,bookId,JSON.stringify({ bookData: book,expectedBookRevision: version,...extra })]);

test('every legacy fixture retains exact text, spacing, Unicode, blank leaves, and order on read',() => {
  for(const book of legacyBooks) {
    const resolved=model.resolveBook(null,book.pages);
    assert.deepEqual(model.bookPagesText(resolved),book.pages);
    assert.deepEqual(model.pagesFromBookContent(model.bookContentFromPages(book.pages)),book.pages);
    assert.equal(resolved.coverColor,model.DEFAULT_COVER);
  }
  assert.deepEqual(model.pagesFromBookContent('\fA\f\fB\f'),['','A','','B','']);
});
test('adding metadata/functions and opening books does not rewrite existing content',async() => {
  const before=(await db.query('select id,item_name,document_author,document_content,document_pages,book_data from public.market_products order by id')).rows;
  await db.exec(bookSql);
  await db.query("select public.get_discovered_cities('dm')");
  assert.deepEqual((await db.query('select id,item_name,document_author,document_content,document_pages,book_data from public.market_products order by id')).rows,before);
});
test('formatting a safe copy preserves all unrelated legacy pages without truncating long content',async() => {
  const old=legacyBooks[1]; const book=model.resolveBook(null,old.pages);
  book.pages[0]={ kind:'rich',doc:model.editableDocument(old.pages[0].text ?? old.pages[0]) };
  book.pages[0].doc.content[0].content[0].marks=[{ type:'bold' }];
  await save(id(101),book);
  const row=(await db.query('select * from public.market_products where id=$1',[id(101)])).rows[0];
  assert.deepEqual(row.document_pages,old.pages);assert.deepEqual(row.book_data,book);assert.equal(row.document_author,'Original Author');assert.equal(row.book_revision,1);
  const long=model.resolveBook(null,legacyBooks[3].pages); await save(id(103),long);
  assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(103)]),legacyBooks[3].pages);
});
test('headings, alignment, marks, lists, and blank pages survive SQL save/reload',async() => {
  const book={ version:1,coverColor:'#294837',pages:[{ kind:'rich',doc:{ type:'doc',content:[
    { type:'heading',attrs:{ level:1,textAlign:'center' },content:[{ type:'text',text:'Chapter One',marks:[{ type:'bold' }] }] },
    { type:'paragraph',attrs:{ textAlign:'right' },content:[{ type:'text',text:'A promise',marks:[{ type:'italic' },{ type:'underline' }] }] },
    { type:'orderedList',attrs:{ start:3,type:null },content:[{ type:'listItem',content:[{ type:'paragraph',content:[{ type:'text',text:'Third thing' }] }] }] },
  ] } },{ kind:'plain',text:'' }] };
  await save(id(100),book);
  assert.deepEqual(await scalar('select book_data from public.market_products where id=$1',[id(100)]),book);
  assert.deepEqual(await scalar('select public.book_plain_pages($1::jsonb)',[JSON.stringify(book)]),model.bookPagesText(book));
  const recolored={...book,coverColor:'#652b39'};await save(id(100),recolored,1);
  assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(100)]),model.bookPagesText(book));
});
test('stale saves and unapproved editors cannot overwrite a saved book',async() => {
  const book=model.resolveBook(null,['Changed']);
  await assert.rejects(()=>save(id(100),book,0),/changed in another window/);
  await assert.rejects(()=>save(id(102),book,0,'outsider'),/permission/);
  await save(id(102),book,0,'editor',{name:'Forbidden rename',documentVisibility:'for_sale'});
  const row=(await db.query('select item_name,document_visibility from public.market_products where id=$1',[id(102)])).rows[0];
  assert.equal(row.item_name,legacyBooks[2].name);assert.equal(row.document_visibility,'government');
});
test('unsafe executable nodes, attributes, marks and malformed documents are rejected atomically',async() => {
  const book=model.resolveBook(null,['safe']);
  for(const doc of [
    { type:'doc',content:[{ type:'script',text:'alert(1)' }] },
    { type:'doc',content:[{ type:'paragraph',attrs:{ onload:'alert(1)' } }] },
    { type:'doc',content:[{ type:'paragraph',content:[{ type:'text',text:'bad',marks:[{ type:'link',attrs:{ href:'javascript:alert(1)' } }] }] }] },
  ]) await assert.rejects(()=>save(id(104),{...book,pages:[{ kind:'rich',doc }]}),/Unsupported|Invalid/);
  assert.equal(await scalar('select book_revision from public.market_products where id=$1',[id(104)]),0);
});
test('sale-book serializer hides both legacy and formatted contents until authorized',async() => {
  await db.query("update public.market_products set document_visibility='for_sale' where id=$1",[id(100)]);
  const hidden=await scalar('select public.market_product_record_to_json(p,false) from public.market_products p where id=$1',[id(100)]);
  assert.equal(hidden.bookData,null);assert.equal(hidden.documentContent,'');assert.deepEqual(hidden.documentPages,[]);
  assert.equal(hidden.bookCoverColor,'#652b39');
  const visible=await scalar('select public.market_product_record_to_json(p,true) from public.market_products p where id=$1',[id(100)]);
  assert(visible.bookData);assert(visible.documentPages.length);
});
test('new library books use the same structured format and keep intentional blank pages',async() => {
  const book=model.resolveBook(null,['First','','Last']);
  await db.query('select public.save_library_book($1,null,$2,$3::jsonb)',['dm',id(20),JSON.stringify({name:'New Bound Book',kind:'document',section:'Shelf',bookData:book,documentPages:model.bookPagesText(book),documentContent:model.bookContentFromPages(model.bookPagesText(book)),documentVisibility:'government',stockQuantity:0})]);
  const row=(await db.query("select * from public.market_products where item_name='New Bound Book'")).rows[0];
  assert.deepEqual(row.book_data,book);assert.deepEqual(row.document_pages,['First','','Last']);
});
test('purchasing a one-of-a-kind book retains its exact leaves/cover and removes the listing',async() => {
  const source=(await db.query('select * from public.market_products where id=$1',[id(100)])).rows[0];
  await db.query('update public.market_products set price_coin=5,stock_quantity=1,is_available=true where id=$1',[source.id]);
  await db.query('select public.purchase_market_product($1,$2,$3,1)', ['editor',id(11),source.id]);
  const copy=(await db.query('select * from public.inventory_items where item_name=$1',[source.item_name])).rows[0];
  assert.deepEqual(copy.book_data,source.book_data);
  assert.equal(copy.item_description,model.bookContentFromPages(model.bookPagesText(source.book_data)));
  assert.equal(await scalar('select is_available from public.market_products where id=$1',[source.id]),false);
  await assert.rejects(()=>db.query('select public.purchase_market_product($1,$2,$3,1)', ['editor',id(11),source.id]),/not available/);
  assert.equal(await scalar('select total from public.test_wallet where character_id=$1',[id(11)]),99995);
});
test('legacy purchases preserve explicit blank leaves and long content; full inventory leaves the shelf untouched',async() => {
  await db.query("update public.market_products set document_visibility='for_sale',price_coin=5,stock_quantity=1 where id=$1",[id(104)]);
  await db.query('update public.characters set inventory_slots=0 where id=$1',[id(11)]);
  await assert.rejects(()=>db.query('select public.purchase_market_product($1,$2,$3,1)', ['editor',id(11),id(104)]),/Inventory full/);
  assert.equal(await scalar('select total from public.test_wallet where character_id=$1',[id(11)]),99995);
  assert.equal(await scalar('select is_available from public.market_products where id=$1',[id(104)]),true);
  await db.query('update public.characters set inventory_slots=30 where id=$1',[id(11)]);
  await db.query('select public.purchase_market_product($1,$2,$3,1)', ['editor',id(11),id(104)]);
  const book=await scalar('select book_data from public.inventory_items where item_name=$1',[legacyBooks[4].name]);
  assert.deepEqual(model.bookPagesText(book),legacyBooks[4].pages);
});
test('inventory book creation saves the complete document atomically and remains DM-only',async() => {
  const book=model.resolveBook(null,['An inventory book','','Last leaf.']);
  const location={characterId:id(11),slotIndex:4};
  await assert.rejects(()=>db.query('select public.create_inventory_book($1,$2::jsonb,$3,$4,$5::jsonb)', ['editor',JSON.stringify(location),'Secret','Common',JSON.stringify(book)]),/Only the Dungeon Master/);
  await db.query('select public.create_inventory_book($1,$2::jsonb,$3,$4,$5::jsonb)', ['dm',JSON.stringify(location),'Carried Book','Common',JSON.stringify(book)]);
  assert.deepEqual(await scalar("select book_data from public.inventory_items where item_name='Carried Book'"),book);
});
test('gift/trade transfer preserves the complete book instance and historical partial-stack copies',async() => {
  await db.query('insert into public.characters(id,owner_user_id) values($1,$2)',[id(12),id(3)]);
  const before=(await db.query("select * from public.inventory_items where item_name='Carried Book'")).rows[0];
  await db.query('select public.transfer_trade_inventory_item($1,$2,$3,1)',[before.id,id(11),id(12)]);
  const after=(await db.query('select * from public.inventory_items where id=$1',[before.id])).rows[0];
  assert.equal(after.character_id,id(12));assert.deepEqual(after.book_data,before.book_data);assert.equal(after.item_description,before.item_description);
  await db.query('update public.inventory_items set quantity=2 where id=$1',[before.id]);
  await db.query('select public.transfer_trade_inventory_item($1,$2,$3,1)',[before.id,id(12),id(11)]);
  const copy=(await db.query("select * from public.inventory_items where item_name='Carried Book' and character_id=$1",[id(11)])).rows[0];
  assert.notEqual(copy.id,before.id);assert.deepEqual(copy.book_data,before.book_data);assert.equal(copy.item_description,before.item_description);
});
test('invalid cover metadata and excessive nesting fail without changing stored content; private helpers are not public RPCs',async() => {
  const book=model.resolveBook(null,['safe']);
  await assert.rejects(()=>save(id(105),{...book,coverColor:'red;background:url(evil)'}),/Invalid book metadata/);
  let node={type:'paragraph',content:[{type:'text',text:'deep'}]};
  for(let i=0;i<45;i++)node={type:'bulletList',content:[{type:'listItem',content:[node]}]};
  await assert.rejects(()=>save(id(105),{...book,pages:[{kind:'rich',doc:{type:'doc',content:[node]}}]}),/Invalid book document structure/);
  await db.exec('set role anon');
  try{await assert.rejects(()=>db.query('select public.assert_book_data($1::jsonb)',[JSON.stringify(book)]),/permission denied/);}finally{await db.exec('reset role');}
});
test('inventory and house book editors preserve full documents and reject stale or unauthorized saves',async() => {
  const data=model.resolveBook(null,['A long manuscript. '.repeat(160),'','Tail']);
  const item=await scalar("select id from public.inventory_items where item_name='Carried Book' and character_id=$1",[id(11)]);
  await db.query('select public.update_inventory_item_state_impl($1,$2,$3::jsonb)',['dm',item,JSON.stringify({bookData:data,expectedBookRevision:0})]);
  assert.equal(await scalar('select item_description from public.inventory_items where id=$1',[item]),model.bookContentFromPages(model.bookPagesText(data)));
  await assert.rejects(()=>db.query('select public.update_inventory_item_state_impl($1,$2,$3::jsonb)',['dm',item,JSON.stringify({bookData:data,expectedBookRevision:0})]),/changed in another window/);
  await assert.rejects(()=>db.query('select public.update_inventory_item_state_impl($1,$2,$3::jsonb)',['editor',item,JSON.stringify({bookData:data,expectedBookRevision:1})]),/Only the Dungeon Master/);
  await db.query('insert into public.storage_properties values($1,$2,$3)',[id(30),id(2),'house']);
  await db.query('update public.inventory_items set character_id=null,property_id=$1 where id=$2',[id(30),item]);
  const colored={...data,coverColor:'#263951'};
  await db.query('select public.update_house_inventory_item_state($1,$2,$3,$4::jsonb)',['dm',item,id(11),JSON.stringify({bookData:colored,expectedBookRevision:1})]);
  assert.deepEqual(await scalar('select book_data from public.inventory_items where id=$1',[item]),colored);
  assert.equal(await scalar('select item_description from public.inventory_items where id=$1',[item]),model.bookContentFromPages(model.bookPagesText(data)));
});
test('DM-created house books use the same data model and cannot be created in stables',async() => {
  const data=model.resolveBook(null,['House copy','','End']);
  await db.query('select public.create_inventory_book($1,$2::jsonb,$3,$4,$5::jsonb)', ['dm',JSON.stringify({homeSource:'static',homeId:id(30),slotIndex:6}), 'House Book','Common',JSON.stringify(data)]);
  assert.deepEqual(await scalar("select book_data from public.inventory_items where item_name='House Book'"),data);
  await db.query('insert into public.storage_properties values($1,$2,$3)',[id(31),id(2),'stable']);
  await assert.rejects(()=>db.query('select public.create_inventory_book($1,$2::jsonb,$3,$4,$5::jsonb)', ['dm',JSON.stringify({homeSource:'static',homeId:id(31),slotIndex:0}), 'Wrong Stable','Common',JSON.stringify(data)]),/not stable slots/);
});
test('new book save entry points delegate to the same authorized inventory, house, and Wagon Home writers',async()=>{
  const data=model.resolveBook(null,['Entry-point test','','Tail']);
  const carried=await scalar("select id from public.inventory_items where item_name='Carried Book' and character_id=$1",[id(12)]);
  await db.query('select public.save_inventory_book($1,$2,$3,$4::jsonb)',['dm',carried,id(12),JSON.stringify({bookData:data,expectedBookRevision:0})]);
  assert.deepEqual(await scalar('select book_data from public.inventory_items where id=$1',[carried]),data);
  const house=await scalar("select id from public.inventory_items where item_name='House Book'");
  await db.query('select public.save_inventory_book($1,$2,$3,$4::jsonb)',['dm',house,id(11),JSON.stringify({bookData:data,expectedBookRevision:0})]);
  assert.deepEqual(await scalar('select book_data from public.inventory_items where id=$1',[house]),data);
  await db.query("insert into public.inventory_items(id,character_id,item_name,item_type,is_storage,storage_capacity,slot_index) values($1,$2,'Wagon Home','storage',true,40,10)",[id(40),id(12)]);
  await db.query('select public.create_inventory_book($1,$2::jsonb,$3,$4,$5::jsonb)',['dm',JSON.stringify({homeSource:'mobile',homeId:id(40),slotIndex:0}),'Wagon Book','Common',JSON.stringify(data)]);
  const wagon=await scalar("select id from public.inventory_items where item_name='Wagon Book'");
  await db.query('select public.save_inventory_book($1,$2,$3,$4::jsonb)',['dm',wagon,id(12),JSON.stringify({bookData:{...data,coverColor:'#444441'},expectedBookRevision:0})]);
  assert.equal(await scalar('select book_data->>\'coverColor\' from public.inventory_items where id=$1',[wagon]),'#444441');
  await assert.rejects(()=>db.query('select public.save_inventory_book($1,$2,$3,$4::jsonb)',['editor',wagon,id(12),JSON.stringify({bookData:data,expectedBookRevision:1})]),/Only the Dungeon Master/);
});
test('legacy writes advance revisions and cannot be silently overwritten by a stale formatted-book save',async()=>{
  await db.query("insert into public.market_products(id,vendor_id,product_key,item_name,item_type,product_kind,document_pages) values($1,$2,'legacy-stale','Legacy Concurrent Book','book','document','[\"Original\"]')",[id(200),id(20)]);
  await db.query('select public.update_market_product($1,$2,$3::jsonb)',['dm',id(200),JSON.stringify({documentPages:['Changed in an older tab']})]);
  await assert.rejects(()=>db.query('select public.save_library_book($1,$2,null,$3::jsonb)',['dm',id(200),JSON.stringify({bookData:model.resolveBook(null,['Old draft']),expectedBookRevision:0})]),/changed in another window/);
  assert.deepEqual(await scalar('select document_pages from public.market_products where id=$1',[id(200)]),['Changed in an older tab']);
});
test('all five preset sizes round-trip with mixed marks without changing text, pages, or cover',async()=>{
  const doc={type:'doc',content:[{type:'paragraph',content:model.BOOK_FONT_SIZES.map(size=>({type:'text',text:`Size ${size}. `,marks:[{type:'fontSize',attrs:{size}},{type:'bold'},{type:'italic'},{type:'underline'}]}))}]};
  const book={version:1,coverColor:'#294837',pages:[{kind:'rich',doc},{kind:'plain',text:''},{kind:'plain',text:'Untouched\r\n\r\nLast leaf'}]};
  assert.deepEqual(model.readBookData(book),book);
  await db.query('select public.save_library_book($1,null,$2,$3::jsonb)',['dm',id(20),JSON.stringify({name:'Font Size Test',kind:'document',section:'Shelf',bookData:book,documentPages:model.bookPagesText(book),documentContent:model.bookContentFromPages(model.bookPagesText(book)),documentVisibility:'government'})]);
  const saved=(await db.query("select book_data,document_pages from public.market_products where item_name='Font Size Test'")).rows[0];
  assert.deepEqual(saved.book_data,book);assert.deepEqual(saved.document_pages,model.bookPagesText(book));
  assert.equal(saved.document_pages[0],'Size 1. Size 2. Size 3. Size 4. Size 5. ');
});

test('font sizes accept only five numeric presets and reject arbitrary styling without any rewrite',async()=>{
  const old=(await db.query('select * from public.market_products where id=$1',[id(105)])).rows[0];
  for(const attrs of [{size:0},{size:6},{size:1.5},{size:'5'},{size:5,color:'red'},{size:5,style:'position:fixed'},{}]){
    const book={version:1,coverColor:model.DEFAULT_COVER,pages:[{kind:'rich',doc:{type:'doc',content:[{type:'paragraph',content:[{type:'text',text:'Safe text',marks:[{type:'fontSize',attrs}]}]}]}}]};
    assert.equal(model.readBookData(book),null);
    await assert.rejects(()=>save(id(105),book),/Unsupported text mark/);
  }
  assert.deepEqual((await db.query('select * from public.market_products where id=$1',[id(105)])).rows[0],old);
});

test.after(async()=>db.close());

test('line spacing round-trips independently of font marks and rejects unsupported values',async()=>{
  const makeBook=presets=>({version:1,coverColor:model.DEFAULT_COVER,pages:[{kind:'rich',doc:{type:'doc',content:presets.map(lineSpacing=>({
    type:'paragraph',attrs:{lineSpacing},content:[{type:'text',text:'Same text',marks:[{type:'fontSize',attrs:{size:4}}]}]
  }))}},{kind:'plain',text:''}]});
  const book=makeBook([null,1,2,3,4,5,...model.BOOK_LINE_SPACINGS]);
  assert.equal(model.bookLineSpacingRatio(null),'1.72');
  assert.deepEqual([1,2,3,4,5].map(model.bookLineSpacingRatio),['1.52','1.62','1.72','1.82','1.92']);
  assert.deepEqual(model.readBookData(book),book);
  assert.deepEqual(await scalar('select public.assert_book_data($1::jsonb)',[JSON.stringify(book)]),book);
  for(const spacing of [0,6,2.5,'3','1.91','9.00']){
    const invalid=makeBook([spacing]);
    assert.equal(model.readBookData(invalid),null);
    await assert.rejects(()=>scalar('select public.assert_book_data($1::jsonb)',[JSON.stringify(invalid)]),/Invalid book line spacing/);
  }
});
