import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { chromium } from 'playwright';
import sharp from 'sharp';
import { loadSource } from './test-support/load-project-source.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const fixture = path.join(root, 'src', 'app', 'catalog-test-fixture');
const screenshots = path.join(root, 'outputs', 'catalog-browser');
const generatedEnv = path.join(root, 'next-env.d.ts');
const previousEnv = fs.existsSync(generatedEnv) ? fs.readFileSync(generatedEnv) : null;
const origin = '127.0.0.1';
const db = new PGlite({ extensions: { citext, pgcrypto } });
const token = 'catalog-browser-local-dm';
const playerToken = 'catalog-browser-local-player';
const listen = (server) => new Promise((resolve, reject) => server.once('error', reject).listen(0, origin, resolve));
const close = (server) => new Promise((resolve) => server.close(resolve));
let browser, next, api, stdout = '', createdFixture = false;
try {
  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions; set check_function_bodies=off');
  for (const part of [1, 2]) await db.exec(fs.readFileSync(path.join(root, 'supabase', `RUN_THIS_IN_SUPABASE_PART_${part}.sql`), 'utf8'));
  await db.exec('set check_function_bodies=on');
  await db.query(`with dm as (
    insert into public.profiles (username,display_name,password_hash,role) values ('browserdm','Browser DM',repeat('x',30),'dm') returning id
  ) insert into public.app_sessions(profile_id,token_hash)
    select id,encode(extensions.digest($1::text,'sha256'),'hex') from dm`, [token]);
  const mageCharacter = (await db.query(`insert into public.characters(name,class_key,class_name,inventory_slots,max_hp,current_hp,attributes)
    values ('Test Mage','mage','Mage',10,100,80,'{"intelligence":20}') returning id`)).rows[0].id;
  const giftRecipient = (await db.query(`with player as (
    insert into public.profiles(username,display_name,password_hash,role)
      values('browserplayer','Browser Player',repeat('p',30),'player') returning id
  ), session as (insert into public.app_sessions(profile_id,token_hash)
    select id,encode(extensions.digest($1::text,'sha256'),'hex') from player)
  insert into public.characters(name,owner_user_id,inventory_slots)
    select 'Browser Recipient',id,8 from player returning id`,[playerToken])).rows[0].id;
  api = http.createServer(async (request, response) => {
    response.setHeader('Content-Type', 'application/json');
    try {
      const chunks = [];
      for await (const chunk of request) chunks.push(chunk);
      const args = JSON.parse(Buffer.concat(chunks).toString() || '{}');
      const name = request.url.split('/').at(-1);
      const json = (value) => value == null ? null : JSON.stringify(value);
      const rpc = {
        get_campaign_session: ['select to_jsonb(s) data from public.get_campaign_session($1) s', []],
        get_dashboard_state: ['select public.get_dashboard_state($1) data', []],
        get_discovered_cities: ['select public.get_discovered_cities($1) data', []],
        get_the_plot: ['select public.get_the_plot($1) data', []],
        save_plot_objective: ['select public.save_plot_objective($1,$2,$3::jsonb) data', [args.p_id,json(args.p_details)]],
        get_plot_image: ['select public.get_plot_image($1,$2,$3) data', [args.p_kind,args.p_revision]],
        save_plot_image: ['select public.save_plot_image($1,$2,$3) data', [args.p_kind,args.p_image]],
        get_dm_inventories: ['select public.get_dm_inventories($1,$2) data', [args.p_inventory]],
        manage_dm_inventory: ['select public.manage_dm_inventory($1,$2,$3,$4::jsonb) data', [args.p_inventory,args.p_action,json(args.p_details)]],
        get_update_assets: ['select public.get_update_assets($1) data', []],
        get_character_ledger: ['select public.get_character_ledger($1) data', []],
        save_item_catalog_definition: ['select public.save_item_catalog_definition($1,$2,$3,$4::jsonb) data',
          [args.p_item_id, args.p_source_id, json(args.p_patch)]],
        save_guided_item: ['select public.save_guided_item($1,$2::jsonb,$3::jsonb,$4,$5,$6) data',
          [json(args.p_draft), json(args.p_destination), args.p_catalog_id, args.p_source_id, args.p_instance_id]],
        preview_item_equipment: ['select public.preview_item_equipment($1,$2,$3,$4::jsonb,$5) data',
          [args.p_character_id, args.p_slot, json(args.p_draft), args.p_instance_id]],
        get_item_workbook_state: ['select public.get_item_workbook_state($1,$2,$3) data',[args.p_version??null,args.p_variant??'approved']],
        apply_item_workbook: ['select public.apply_item_workbook($1,$2,$3::jsonb,$4,$5,$6,$7) data',
          [args.p_fingerprint,json(args.p_changes),args.p_filename,args.p_original,args.p_kind??'import',args.p_validate??false]]
      }[name];
      const result = rpc && await db.query(rpc[0], [args.p_session_token, ...rpc[1]]);
      if (!result) throw new Error(`Unmocked transport: ${name}`);
      response.end(JSON.stringify(result.rows[0]?.data ?? null));
    } catch (error) {
      response.statusCode = 400;
      response.end(JSON.stringify({ message: error.message, code: error.code ?? 'P0001' }));
    }
  });
  await listen(api);
  const ephemeral = http.createServer();
  await listen(ephemeral);
  const port = ephemeral.address().port;
  await close(ephemeral);
  fs.mkdirSync(fixture);
  createdFixture = true;
  fs.copyFileSync(path.join(root, 'scripts/test-support/catalog-workbench.tsx.fixture'), path.join(fixture, 'page.tsx'));
  fs.mkdirSync(screenshots, { recursive: true });
  const nextRoot = path.join(root, '.next');
  fs.mkdirSync(nextRoot, { recursive: true });
  fs.writeFileSync(path.join(nextRoot, 'catalog-browser-tsconfig.json'), JSON.stringify({
    extends: '../tsconfig.json', include: ['../next-env.d.ts', '../src/**/*.ts', '../src/**/*.tsx']
  }));
  next = spawn(process.execPath, ['node_modules/next/dist/bin/next', 'dev', '--webpack', '--hostname', origin, '--port', String(port)], {
    cwd: root, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, ARTA_CATALOG_BROWSER_TEST: '1', NEXT_TELEMETRY_DISABLED: '1', NEXT_PUBLIC_SUPABASE_URL: `http://${origin}:${api.address().port}`, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: 'catalog-test-key' }
  });
  next.stdout.on('data', (value) => { stdout += value; });
  next.stderr.on('data', (value) => { stdout += value; });
  const base = `http://${origin}:${port}`;
  const url = `${base}/catalog-test-fixture`;
  const deadline = Date.now() + 90000;
  let ready = false;
  while (!ready && Date.now() < deadline && next.exitCode === null) {
    try { ready = (await fetch(url, { signal: AbortSignal.timeout(3000) })).ok; } catch { /* Dev server is compiling. */ }
    if (!ready) await new Promise((resolve) => setTimeout(resolve, 250));
  }
  assert.ok(ready, 'Catalog preview did not start.');

  browser = await chromium.launch({ headless: true, ...(process.platform === 'win32' ? { channel: 'msedge' } : {}) });
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  await context.addCookies([{ name: 'arta_campaign_session', value: token, url: base }]);
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (error) => errors.push(error.message));
  await page.goto(url);
  await page.getByRole('button', { name: 'Item Catalog', exact: true }).click();
  await page.getByRole('button', { name: 'Next catalog page' }).click();
  await page.getByText(/Page 2 of/).waitFor();
  await page.getByRole('button', { name: 'Previous catalog page' }).click();
  await page.getByText(/Page 1 of/).waitFor();
  await page.getByLabel('Search items').fill('Dragonscale Bow');
  await page.getByRole('button', { name: /Dragonscale Bow/ }).waitFor();
  await page.getByLabel('Filter by type').selectOption('pet');
  await page.getByText('No items match these filters.').waitFor();
  await page.getByLabel('Filter by type').selectOption('');
  await page.getByRole('button', { name: 'Clear filters' }).click();
  assert.equal(await page.getByLabel('Search items').inputValue(),'');
  const rarity = page.getByLabel('Filter by rarity');
  const options = await rarity.locator('option').allTextContents();
  assert.deepEqual(options.slice(-3), ['Legendary', 'Ascendant', 'Mythical']);

  await page.getByRole('button', { name: 'Create item', exact: true }).click();
  const dialog = page.getByRole('dialog');
  const nextStep = () => dialog.getByRole('button', { name: 'Continue', exact: true }).click();
  const step = name => dialog.getByRole('list', { name: 'Item creation progress' }).getByRole('button', { name }).click();
  await nextStep();
  await dialog.getByRole('alert').getByText('Enter an item name.').waitFor();
  assert.equal(await dialog.getByText(/random loot|Add modifier/).count(), 0);
  await dialog.getByLabel('Name', { exact: true }).fill('Crimson Wayfarer');
  await dialog.getByLabel('Type', { exact: true }).selectOption('weapon');
  await dialog.getByLabel('Rarity', { exact: true }).selectOption('Ascendant');
  assert.ok(await dialog.getByRole('complementary', { name: 'Live item preview' }).getByText('Crimson Wayfarer', { exact: true }).count());
  await nextStep();
  await dialog.getByLabel('Description', { exact: true }).fill('The early watch carried this blade.');
  await nextStep();
  assert.equal(await dialog.getByLabel(/Exalted Weapon/).isChecked(), false);
  assert.equal(await dialog.getByLabel(/Legendary Weapon/).count(), 0);
  await step(/Basic/);
  await dialog.getByLabel('Rarity', { exact: true }).selectOption('Legendary');
  await step(/Effects/);
  await dialog.getByLabel(/Exalted Weapon/).waitFor();
  await step(/Basic/);
  await dialog.getByLabel('Rarity', { exact: true }).selectOption('Ascendant');
  await step(/Effects/);
  await dialog.getByLabel(/Exalted Weapon/).check();
  await dialog.getByRole('button', { name: 'Add modifier' }).click();
  const mage = dialog.locator('fieldset').nth(0);
  await mage.getByLabel('Statistic').selectOption('intelligence');
  await mage.getByLabel('Adjustment').selectOption('percent');
  await mage.getByLabel('Value').fill('10');
  await mage.getByLabel('Class').selectOption('mage');
  await dialog.getByRole('button', { name: 'Add modifier' }).click();
  const ranger = dialog.locator('fieldset').nth(1);
  await ranger.getByLabel('Statistic').selectOption('accuracy');
  await ranger.getByLabel('Value').fill('3');
  await ranger.getByLabel('Class').selectOption('ranger');
  await dialog.getByRole('button', { name: 'Add ability' }).click();
  await dialog.getByLabel('Ability name').fill('Keeper of the Watch');
  await dialog.getByLabel('Ability description').fill('The blade remembers its keeper.');
  await nextStep();
  await dialog.getByLabel('Icon', { exact: true }).selectOption('tool');
  await dialog.getByText('Keeper of the Watch', { exact: true }).waitFor();
  await nextStep();
  await dialog.getByText('Test on Character', { exact: true }).click();
  await dialog.getByLabel('Test character').selectOption(mageCharacter);
  await dialog.getByRole('button', { name: 'Test loadout' }).click();
  const projection = dialog.getByRole('table', { name: 'Projected statistics' });
  await projection.getByRole('row', { name: /Intelligence 20 22/ }).waitFor();
  await dialog.getByText('Inactive for Mage', { exact: true }).waitFor();
  assert.equal((await db.query('select count(*)::int n from public.inventory_items')).rows[0].n, 0);
  await page.screenshot({ path: path.join(screenshots, 'creator-review-desktop.png') });
  await dialog.getByLabel('Recipient').selectOption(mageCharacter);
  await dialog.getByRole('button', { name: 'Confirm creation' }).click();
  await dialog.getByRole('heading', { name: 'Crimson Wayfarer' }).waitFor();
  assert.ok(await dialog.locator('.rarity-ascendant').evaluate((node) => getComputedStyle(node).backgroundImage.includes('gradient')));
  await dialog.getByText('+10% Intelligence', { exact: true }).waitFor();
  assert.equal(await dialog.getByText('Active', { exact: true }).count(), 0, 'A catalog inspection must not invent a class.');
  assert.equal((await db.query('select count(*)::int n from public.inventory_items where item_catalog_id is not null')).rows[0].n, 1);

  await dialog.getByRole('button', { name: 'Edit item', exact: true }).click();
  await step(/Properties/);
  assert.equal(await page.getByLabel('Material', { exact: true }).count(), 0);
  assert.equal(await page.getByLabel('Category', { exact: true }).count(), 0);
  await dialog.getByLabel('Description', { exact: true }).fill('A revised account of the early watch.');
  await step(/Review/);
  await dialog.getByRole('button', { name: 'Save changes' }).click();
  await dialog.getByText('A revised account of the early watch.').waitFor();
  await dialog.getByRole('button', { name: 'Duplicate item', exact: true }).click();
  await dialog.getByLabel('Name', { exact: true }).fill('Crimson Wayfarer Replica');
  await step(/Review/);
  await dialog.getByRole('button', { name: 'Confirm creation' }).click();
  await dialog.getByRole('heading', { name: 'Crimson Wayfarer Replica' }).waitFor();
  await dialog.getByText('+3 Accuracy', { exact: true }).waitFor();
  await dialog.getByRole('button', { name: 'Edit item', exact: true }).click();
  await step(/Effects & Abilities/);
  await dialog.getByRole('button', { name: 'Remove effect 2' }).click();
  await step(/Review/);
  await dialog.getByRole('button', { name: 'Save changes' }).click();
  await dialog.getByRole('heading', { name: 'Crimson Wayfarer Replica' }).waitFor();
  assert.equal(await dialog.getByText('+3 Accuracy', { exact: true }).count(), 0);
  await dialog.getByRole('button', { name: 'Archive item' }).click();
  await dialog.getByRole('button', { name: 'Archive definition' }).click();
  await dialog.getByRole('button', { name: 'Restore item' }).waitFor();
  await dialog.getByRole('button', { name: 'Close' }).click();
  await page.getByLabel('Search items').fill('Crimson Wayfarer');
  await rarity.selectOption('Ascendant');
  const replica = page.getByRole('button', { name: /Crimson Wayfarer Replica/ });
  assert.equal(await replica.count(), 0);
  await page.getByLabel('Catalog status').selectOption('archived');
  await replica.click();
  await dialog.getByRole('button', { name: 'Restore item' }).click();
  await dialog.getByRole('button', { name: 'Archive item' }).waitFor();
  await dialog.getByRole('button', { name: 'Close' }).click();
  await page.getByLabel('Catalog status').selectOption('active');
  await replica.waitFor();
  await page.getByLabel('Sort items').selectOption('rarity');
  assert.ok(await page.getByLabel('Search items').evaluate((input) => {
    const icon = input.parentElement.querySelector('svg');
    return input.getBoundingClientRect().left + parseFloat(getComputedStyle(input).paddingLeft) > icon.getBoundingClientRect().right;
  }), 'The search icon covers the entered text.');
  await page.screenshot({ path: path.join(screenshots, 'desktop.png'), fullPage: true });

  await page.getByRole('button', { name: 'Create item', exact: true }).click();
  await dialog.getByLabel('Name', { exact: true }).fill('Browser Ore');
  await dialog.getByLabel('Type', { exact: true }).selectOption('ore');
  await dialog.getByRole('radio', { name: /Independent one-off/ }).check();
  await nextStep();
  assert.equal(await dialog.getByText('Two-handed weapon').count(), 0);
  await dialog.getByLabel('Quantity units').selectOption('0.5');
  await dialog.getByLabel('Stackable').setChecked(true);
  await step(/Review/);
  await dialog.getByRole('button', { name: 'Confirm creation' }).click();
  await dialog.getByRole('alert').getByText(/Choose a destination/).waitFor();
  await dialog.getByLabel('Recipient').selectOption(mageCharacter);
  await dialog.getByLabel('Quantity', { exact: true }).fill('1.5');
  await dialog.getByRole('button', { name: 'Confirm creation' }).click();
  await dialog.waitFor({ state: 'hidden' });
  assert.equal((await db.query("select quantity::float n from public.inventory_items where item_name='Browser Ore' and item_catalog_id is null")).rows[0].n, 1.5);

  await page.setViewportSize({ width: 360, height: 740 });
  await replica.click();
  const bounds = await dialog.locator('.modal-panel').boundingBox();
  assert.ok(bounds && bounds.x >= 0 && bounds.x + bounds.width <= 360);
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));
  await page.screenshot({ path: path.join(screenshots, 'mobile.png'), fullPage: true });
  await dialog.getByRole('button', { name: 'Edit item' }).click();
  const wizardBounds = await dialog.locator('.modal-panel').boundingBox();
  assert.ok(wizardBounds && wizardBounds.x >= 12 && wizardBounds.x + wizardBounds.width <= 348);
  await step(/Effects & Abilities/);
  const mobileEffect = dialog.locator('fieldset').first();
  await mobileEffect.scrollIntoViewIfNeeded();
  for (const field of await mobileEffect.locator('input,select,button').all()) {
    const box = await field.boundingBox();
    assert.ok(box && box.x >= 0 && box.x + box.width <= 360, 'A modifier input exceeds the mobile viewport.');
  }
  await page.screenshot({ path: path.join(screenshots, 'equipment-editor-mobile.png'), fullPage: true });
  await step(/Basics/);
  await dialog.getByLabel('Name', { exact: true }).fill('Do not save');
  await dialog.getByRole('button', { name: 'Close' }).click();
  await dialog.getByText('Discard the unsaved changes?').waitFor();
  await dialog.getByRole('button', { name: 'Keep editing' }).click();
  assert.equal(await dialog.getByLabel('Name', { exact: true }).inputValue(), 'Do not save');
  await dialog.getByRole('button', { name: 'Close' }).click();
  await dialog.getByRole('button', { name: 'Discard changes' }).click();
  await dialog.getByRole('heading', { name: 'Crimson Wayfarer Replica' }).waitFor();
  await dialog.getByRole('button', { name: 'Close' }).click();
  await page.getByRole('button', { name: 'Inspect as Ranger' }).click();
  await page.getByRole('heading', { name: 'Ranger equipment inspection' }).waitFor();
  await page.getByText('Inactive for Ranger', { exact: true }).waitFor();
  await page.getByText('+10% Intelligence', { exact: true }).waitFor();
  await page.getByText('+3 Accuracy', { exact: true }).waitFor();
  await page.getByText('Active', { exact: true }).last().waitFor();
  await page.screenshot({ path: path.join(screenshots, 'equipment-effects-mobile.png'), fullPage: true });
  await page.setViewportSize({width:1280,height:900});
  await page.getByRole('button',{name:'Spreadsheet Management'}).click();
  const download=page.waitForEvent('download');
  await page.getByRole('button',{name:'Export Current Workbook'}).click();
  assert.match((await download).suggestedFilename(),/\.xlsx$/);
  const {workbookRows}=loadSource('src/features/exploration/itemWorkbook.ts');
  const {writeWorkbook}=loadSource('src/features/exploration/itemWorkbookPackage.ts');
  const state=(await db.query('select public.get_item_workbook_state($1) data',[token])).rows[0].data;
  const data=workbookRows(state);
  data.loot.find(row=>row[0]==='Torch')[6]=112;
  const amended=await writeWorkbook(data.loot,data.details);
  await page.getByRole('button',{name:'Import Workbook',exact:true}).click();
  await dialog.getByText(/Nothing changes until you confirm/).waitFor();
  const chooser=page.waitForEvent('filechooser');
  await dialog.getByRole('button',{name:'Choose .xlsx File'}).click();
  await (await chooser).setFiles({name:'Test loot amendment.xlsx',mimeType:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',buffer:amended});
  await dialog.getByRole('heading',{name:'Import Review'}).waitFor();
  await dialog.getByRole('button',{name:'Modified (1)'}).waitFor();
  await dialog.getByText('Torch',{exact:true}).click();
  await dialog.getByText('Loot: weight',{exact:true}).waitFor();
  assert.match(await dialog.locator('dd').last().innerText(),/112/);
  await page.screenshot({path:path.join(screenshots,'workbook-review-desktop.png')});
  await page.setViewportSize({width:360,height:740});
  await dialog.getByRole('button',{name:'Review Summary'}).waitFor();
  assert.ok(await dialog.locator('.modal-panel').evaluate(el=>el.getBoundingClientRect().right<=innerWidth));
  await page.screenshot({path:path.join(screenshots,'workbook-review-mobile.png')});
  assert.equal(Number((await db.query("select loot_weight from public.loot_items where item_name='Torch'")).rows[0].loot_weight),100);
  await dialog.getByRole('button',{name:'Review Summary'}).click();
  await dialog.getByText('Items to modify',{exact:true}).waitFor();
  await dialog.getByRole('button',{name:'Confirm Import'}).click();
  await page.getByText(/Import approved/).waitFor();
  assert.equal(Number((await db.query("select loot_weight from public.loot_items where item_name='Torch'")).rows[0].loot_weight),112);
  await page.getByRole('button',{name:'Import History'}).click();
  await dialog.getByRole('button',{name:'Original upload'}).waitFor();
  await dialog.getByRole('button',{name:'Before update'}).waitFor();
  await dialog.getByRole('button',{name:'Close'}).click();
  await page.setViewportSize({width:1280,height:900});
  await page.getByRole('button',{name:'Campaign fixture'}).click();
  const plot = page.getByRole('button',{name:'The Plot',exact:true});
  const plotBox = await plot.boundingBox();
  const navBox = await page.locator('nav.campaign-nav').boundingBox();
  assert.ok(plotBox && navBox && plotBox.x<30 && plotBox.y>navBox.y-160 && plotBox.y+plotBox.height<=navBox.y);
  await plot.click();
  await dialog.getByRole('heading',{name:'The Plot',exact:true}).waitFor();
  async function addObjective(title, classification, order, description = 'The expedition returns before midnight.') {
    await dialog.getByRole('button',{name:'Objective',exact:true}).click();
    await dialog.getByLabel('Title',{exact:true}).fill(title);
    await dialog.getByLabel('Classification').selectOption(classification);
    await dialog.getByLabel('Display order').fill(String(order));
    await dialog.getByLabel('Description').fill(description);
    await dialog.getByRole('button',{name:'Save objective'}).click();
    await dialog.getByText(title,{exact:true}).waitFor();
  }
  await addObjective('The Candlemaker','side',0);
  await addObjective('Find the Gate','main',20);
  await addObjective('Survey the Road','main',10);
  assert.deepEqual(await dialog.locator('li strong').allTextContents(),['Survey the Road','Find the Gate','The Candlemaker']);
  assert.equal(await dialog.locator('.plot-quest-copy p:visible').count(),3,'Desktop keeps every description visible');
  assert.equal(await dialog.locator('.plot-quest-toggle:visible').count(),0);
  const panel = await dialog.locator('.modal-panel').boundingBox();
  assert.ok(panel.width > 1160 && panel.height > 810 && panel.x >= 0 && panel.y >= 0);
  const [mainBorder,sideBorder] = await dialog.locator('.plot-quest-group').evaluateAll(groups =>
    groups.map(group => getComputedStyle(group.querySelector('li')).borderLeftColor));
  assert.notEqual(mainBorder,sideBorder,'Main Story and Side Plot cards have distinct treatments');
  await dialog.getByRole('button',{name:'Edit Find the Gate'}).click();
  await dialog.getByLabel('Completed',{exact:true}).check();
  await dialog.getByRole('button',{name:'Save objective'}).click();
  await dialog.getByText('Find the Gate',{exact:true}).waitFor({state:'hidden'});
  await dialog.getByLabel('Show completed').check();
  await dialog.getByText('Find the Gate',{exact:true}).waitFor();

  await dialog.getByRole('button',{name:'Artwork',exact:true}).click();
  async function sendArtwork(label, width, height) {
    const pixels = Buffer.alloc(width*height*4);
    for (let y=3; y<height-3; y++) for (let x=3; x<width-3; x++) {
      const offset=(y*width+x)*4;
      pixels.set([130,91,48,255],offset);
    }
    const buffer=await sharp(pixels,{raw:{ width,height,channels:4 }}).png().toBuffer();
    await dialog.getByLabel(label,{exact:true}).setInputFiles({name:'art.png',mimeType:'image/png',buffer});
  }
  await sendArtwork('Floating button image',48,48);
  await plot.locator('img').waitFor();
  const iconSrc=await plot.locator('img').getAttribute('src');
  if (process.env.ARTA_PLOT_PORTRAIT) {
    await dialog.getByLabel('NPC portrait',{exact:true}).setInputFiles(process.env.ARTA_PLOT_PORTRAIT);
  } else {
    await sendArtwork('NPC portrait',96,126);
  }
  const npc=dialog.locator('.plot-journal-portrait img');
  const display=dialog.getByRole('img',{name:'Portrait of The Plot'});
  await display.waitFor();
  assert.ok(await display.evaluate(node=>{
    const frame=node.parentElement.getBoundingClientRect(), image=node.getBoundingClientRect();
    const frameStyle=getComputedStyle(node.parentElement);
    return image.top>=frame.top && image.bottom<=frame.bottom && frame.height>=600 && getComputedStyle(node).objectFit==='contain'
      && frameStyle.backgroundColor==='rgba(0, 0, 0, 0)' && frameStyle.borderTopWidth==='0px';
  }));
  assert.equal(await plot.locator('img').getAttribute('src'),iconSrc);
  assert.notEqual(await npc.getAttribute('src'),iconSrc);
  for (const image of [plot.locator('img'),npc]) {
    const alpha = await image.evaluate(async node=>{
      await node.decode();
      const canvas=document.createElement('canvas');canvas.width=node.naturalWidth;canvas.height=node.naturalHeight;
      const ctx=canvas.getContext('2d');ctx.drawImage(node,0,0);
      const pixels=ctx.getImageData(0,0,canvas.width,canvas.height).data;
      let transparent=false,solid=false;
      for(let i=3;i<pixels.length;i+=4) { transparent ||= pixels[i]===0; solid ||= pixels[i]>=250; }
      return { transparent, solid };
    });
    assert.deepEqual(alpha,{transparent:true,solid:true},'uploaded artwork should retain alpha at its native resolution');
  }
  if (process.env.ARTA_PLOT_PORTRAIT) {
    assert.ok(await dialog.locator('.plot-journal-portrait canvas').evaluate(node => {
      const original=node.previousElementSibling;
      return !node.hidden && node.width < original.naturalWidth && node.height === original.naturalHeight;
    }), 'The broad transparent side margins are compensated without losing the top or bottom of the portrait');
  }
  await dialog.getByRole('button',{name:'Artwork',exact:true}).click();
  await page.screenshot({path:path.join(screenshots,'plot-desktop.png')});
  const beforeScroll=await display.boundingBox();
  await addObjective('Test a Long Quest','side',30,'Follow the river and report what you find. '.repeat(55));
  const objectives=dialog.getByRole('region',{name:'Quest objectives'});
  assert.ok(await objectives.evaluate(node=>{node.scrollTop=node.scrollHeight;return node.scrollTop>0;}));
  assert.deepEqual(await display.boundingBox(),beforeScroll);
  assert.ok(await dialog.getByRole('button',{name:'Close',exact:true}).isVisible());
  await dialog.getByRole('button',{name:'Remove Test a Long Quest',exact:true}).click();
  await dialog.getByRole('button',{name:'Remove objective',exact:true}).click();
  await dialog.getByText('Test a Long Quest',{exact:true}).waitFor({state:'hidden'});
  await dialog.getByRole('button',{name:'Close',exact:true}).click();
  await page.getByRole('button',{name:'DM Inventories',exact:true}).click();
  await dialog.getByRole('heading',{name:'DM Inventories'}).waitFor();
  async function createInventory(name) {
    await dialog.getByRole('button',{name:'Inventory',exact:true}).click();
    await dialog.getByLabel('Inventory name').fill(name);
    await dialog.getByLabel('Slots',{exact:true}).fill('6');
    await dialog.getByRole('button',{name:'Save inventory'}).click();
    await dialog.getByRole('heading',{name,exact:true}).waitFor();
  }
  await createInventory('Quest Rewards');
  await createInventory('Royal Stock');
  await dialog.getByRole('button',{name:'Previous inventory'}).click();
  await dialog.getByRole('heading',{name:'Quest Rewards'}).waitFor();
  await dialog.locator('.inventory-slot').first().click();
  await dialog.getByLabel('Search item catalog').fill('Dragonscale Shield');
  await dialog.getByRole('button',{name:/Dragonscale Shield/}).click();
  await dialog.getByRole('button',{name:'Add catalog item'}).click();
  await dialog.locator('.inventory-slot').filter({hasText:'Dragonscale Shield'}).click();
  await dialog.getByText(/\+2\s*Vitality/).waitFor();
  await dialog.getByText(/\+3\s*Magic Resist/).waitFor();
  await dialog.getByRole('button',{name:'Edit individual item'}).click();
  await dialog.getByRole('heading',{name:'Edit individual item'}).waitFor();
  await step(/Review/);
  await dialog.getByRole('button',{name:'Save changes'}).click();
  await dialog.getByRole('heading',{name:'Dragonscale Shield'}).waitFor();
  assert.equal((await db.query("select count(*)::int count from public.inventory_items where item_name='Dragonscale Shield' and item_catalog_id is not null")).rows[0].count,1);
  await dialog.getByRole('button',{name:'Gift item'}).click();
  await dialog.getByLabel('Recipient',{exact:true}).selectOption(giftRecipient);
  await dialog.getByRole('button',{name:'Review gift'}).click();
  await dialog.getByRole('button',{name:'Confirm gift'}).click();
  await dialog.getByText(/sent to Browser Recipient/).waitFor();
  assert.equal((await db.query("select count(*)::int count from public.inventory_items where item_name='Dragonscale Shield' and character_id=$1",[giftRecipient])).rows[0].count,1);
  await page.setViewportSize({width:360,height:740});
  await page.screenshot({path:path.join(screenshots,'dm-inventories-mobile.png')});
  assert.ok(await dialog.locator('.modal-panel').evaluate(el=>el.getBoundingClientRect().right<=innerWidth && el.scrollWidth<=el.clientWidth));
  await dialog.getByRole('button',{name:'Close',exact:true}).click();

  const playerContext=await browser.newContext({viewport:{width:360,height:740}});
  await playerContext.addCookies([{name:'arta_campaign_session',value:playerToken,url:base}]);
  const playerPage=await playerContext.newPage();
  await playerPage.goto(url);
  await playerPage.getByRole('button',{name:'Campaign fixture'}).click();
  await playerPage.getByRole('button',{name:'The Plot',exact:true}).click();
  const playerPlot=playerPage.getByRole('dialog');
  await playerPlot.getByText('Survey the Road',{exact:true}).waitFor();
  assert.equal(await playerPage.getByRole('button',{name:'DM Inventories',exact:true}).count(),0);
  assert.equal(await playerPlot.getByRole('button',{name:'Artwork',exact:true}).count(),0);
  assert.equal(await playerPlot.getByRole('button',{name:'Edit Survey the Road',exact:true}).count(),0);
  assert.equal(await playerPlot.getByRole('img',{name:'Portrait of The Plot'}).count(),1);
  assert.equal((await playerContext.request.get(`${base}/api/dm-inventories`)).status(),403);
  assert.equal((await playerContext.request.post(`${base}/api/plot`,{data:{details:{title:'Not allowed',description:'',classification:'main',order:0}}})).status(),403);
  assert.equal((await playerContext.request.delete(`${base}/api/plot/images/portrait`)).status(),403);
  assert.ok(await playerPlot.locator('.modal-panel').evaluate(el=>el.getBoundingClientRect().right<=innerWidth && el.scrollWidth<=el.clientWidth));
  const mainQuest=playerPlot.getByRole('button',{name:'Survey the Road',exact:true});
  const sideQuest=playerPlot.getByRole('button',{name:'The Candlemaker',exact:true});
  const visibleDescriptions=playerPlot.locator('.plot-quest-copy p:visible');
  assert.equal(await mainQuest.getAttribute('aria-expanded'),'true');
  assert.equal(await sideQuest.getAttribute('aria-expanded'),'false');
  assert.equal(await visibleDescriptions.count(),1);
  await playerPage.screenshot({path:path.join(screenshots,'plot-player-mobile.png')});
  await sideQuest.click();
  assert.equal(await mainQuest.getAttribute('aria-expanded'),'false');
  assert.equal(await sideQuest.getAttribute('aria-expanded'),'true');
  assert.equal(await visibleDescriptions.count(),1);
  await sideQuest.press('Enter');
  assert.equal(await visibleDescriptions.count(),0);
  await playerPlot.getByLabel('Show completed').check();
  const completedQuest=playerPlot.getByRole('button',{name:'Find the Gate',exact:true});
  await completedQuest.click();
  assert.equal(await completedQuest.getAttribute('aria-expanded'),'true');
  assert.ok(await playerPlot.getByText('Completed',{exact:true}).isVisible());
  await playerPlot.getByLabel('Show completed').uncheck();
  assert.equal(await mainQuest.getAttribute('aria-expanded'),'true');
  for (const [width,height] of [[320,568],[360,740],[667,375]]) {
    await playerPage.setViewportSize({width,height});
    const closeButton=await playerPlot.getByRole('button',{name:'Close',exact:true}).boundingBox();
    assert.ok(closeButton && closeButton.y>=0 && closeButton.y+closeButton.height<height);
    assert.ok(await playerPlot.getByRole('img',{name:'Portrait of The Plot'}).evaluate(el=>{
      const frame=el.parentElement.getBoundingClientRect();
      const panel=el.closest('.modal-panel').getBoundingClientRect();
      const entries=el.closest('.plot-journal').querySelector('.plot-journal-entries').getBoundingClientRect();
      const close=el.closest('.modal-panel').querySelector('button[aria-label="Close"]').getBoundingClientRect();
      const style=getComputedStyle(el);
      return style.objectFit==='cover' && style.objectPosition==='50% 0%' &&
        frame.width>=Math.min(150,innerHeight*.35) && frame.width>frame.height &&
        frame.right<panel.right && frame.bottom<entries.top &&
        (!matchMedia('(30rem <= width < 48rem) and (max-height: 30rem)').matches || frame.right<close.left);
    }),'The mobile portrait fills its crop above the quest list');
    await playerPlot.getByRole('region',{name:'Quest objectives'}).evaluate(el=>{el.scrollTop=0;});
    await playerPage.screenshot({path:path.join(screenshots,`plot-player-${width}x${height}.png`)});
    await playerPlot.getByText('The Candlemaker',{exact:true}).scrollIntoViewIfNeeded();
    assert.ok(await playerPlot.locator('.modal-panel').evaluate(el => {
      const box=el.getBoundingClientRect();
      return box.left>=0 && box.right<=innerWidth && box.bottom<=innerHeight && el.scrollWidth<=el.clientWidth;
    }));
  }
  await playerContext.close();
  assert.deepEqual(errors, []);
  console.log('Catalog, workbook, Plot and DM inventory browser checks passed on desktop and mobile.');
} catch (error) {
  console.error(stdout);
  throw error;
} finally {
  await browser?.close();
  if (next && next.exitCode === null) {
    const stopped = new Promise((resolve) => next.once('exit', resolve));
    next.kill();
    await stopped;
  }
  if (api) await close(api);
  await db.close();
  if (createdFixture) {
    fs.unlinkSync(path.join(fixture, 'page.tsx'));
    fs.rmdirSync(fixture);
    if (fs.existsSync(generatedEnv) && fs.readFileSync(generatedEnv, 'utf8').includes('.next/catalog-browser/')) {
      if (previousEnv) fs.writeFileSync(generatedEnv, previousEnv);
      else fs.unlinkSync(generatedEnv);
    }
  }
}
