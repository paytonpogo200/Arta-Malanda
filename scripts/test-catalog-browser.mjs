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
import { loadSource } from './test-support/load-project-source.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const fixture = path.join(root, 'src', 'app', 'catalog-test-fixture');
const screenshots = path.join(root, 'outputs', 'catalog-browser');
const generatedEnv = path.join(root, 'next-env.d.ts');
const previousEnv = fs.existsSync(generatedEnv) ? fs.readFileSync(generatedEnv) : null;
const origin = '127.0.0.1';
const db = new PGlite({ extensions: { citext, pgcrypto } });
const token = 'catalog-browser-local-dm';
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
  api = http.createServer(async (request, response) => {
    response.setHeader('Content-Type', 'application/json');
    try {
      const chunks = [];
      for await (const chunk of request) chunks.push(chunk);
      const args = JSON.parse(Buffer.concat(chunks).toString() || '{}');
      const name = request.url.split('/').at(-1);
      const json = (value) => value == null ? null : JSON.stringify(value);
      const rpc = {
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
      response.end(JSON.stringify(result.rows[0].data));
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
  assert.deepEqual(errors, []);
  console.log('Catalog and workbook browser passed: guided editing, grants, live testing, workbook export, import review, confirmation, history, and mobile bounds.');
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
