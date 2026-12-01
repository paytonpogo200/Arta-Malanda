import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadSource } from './test-support/load-project-source.mjs';

const {compareItemWorkbook}=loadSource('src/features/exploration/itemWorkbook.ts');
const directory=new URL('../outputs/workbook-tests/',import.meta.url);
const state=JSON.parse(readFileSync(new URL('standard-state.json',directory),'utf8'));
const workbook=readFileSync(new URL('excel-resaved.xlsx',directory));
const review=await compareItemWorkbook(workbook,state);
assert.deepEqual(review.errors,[]);
assert.deepEqual(review.warnings,[]);
assert.deepEqual(review.changes,[]);
console.log('The desktop Excel save/reload detected no formula, dropdown, or item changes.');
