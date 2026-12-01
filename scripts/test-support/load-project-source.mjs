import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const require=createRequire(import.meta.url), root=new URL('../../',import.meta.url);
const modules=new Map();
export function loadSource(path) {
  const url=path instanceof URL?path:new URL(path,root);
  if (modules.has(url.href)) return modules.get(url.href).exports;
  const record={exports:{}};
  modules.set(url.href,record);
  const {outputText}=ts.transpileModule(readFileSync(url,'utf8'),{
    fileName:fileURLToPath(url),compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}
  });
  const resolve=id=>id.startsWith('@/')?loadSource(`src/${id.slice(2)}.ts`):
    id.startsWith('.')?loadSource(new URL(`${id}.ts`,url)):require(id);
  new Function('require','module','exports',outputText)(resolve,record,record.exports);
  return record.exports;
}
