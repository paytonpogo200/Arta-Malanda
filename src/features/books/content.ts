export type BookNode = {
  type: 'doc' | 'paragraph' | 'heading' | 'bulletList' | 'orderedList' | 'listItem' | 'text' | 'hardBreak';
  text?: string;
  attrs?: { level?: number; textAlign?: 'left' | 'center' | 'right' | 'justify'; start?: number };
  marks?: { type: 'bold' | 'italic' | 'underline' | 'fontSize'; attrs?: { size: number } }[];
  content?: BookNode[];
};
export type BookPage = { kind: 'plain'; text: string } | { kind: 'rich'; doc: BookNode; newline?: '\n' | '\r\n' };
export type BookData = { version: 1; coverColor: string; pages: BookPage[]; author?: string };
export const BOOK_FONT_SIZES = [1,2,3,4,5] as const;
export function editableDocument(text: string): BookNode {
  return { type: 'doc',content: text.split(/\r?\n/).map((line) => ({ type: 'paragraph',content: line ? [{ type: 'text',text: line }] : [] })) };
}
export const DEFAULT_COVER = '#5b3118';
export function clearBookDraft(key?: string) {
  if (!key) return;
  try { localStorage.removeItem(key); } catch { /* A blocked browser store must not turn a successful server save into an error. */ }
}
export const COVER_PRESETS = [
  ['Burgundy', '#652b39'], ['Navy', '#263951'], ['Forest', '#294837'], ['Plum', '#4b3055'],
  ['Black', '#20201e'], ['Leather', DEFAULT_COVER], ['Charcoal', '#444441'], ['Ochre', '#9c7433'],
] as const;

// Delimiters are structural; ordinary whitespace and intentionally empty pages are not discarded.
export function pagesFromBookContent(content: string) {
  return content.split(/\r?\n\r?\n--- page ---\r?\n\r?\n|\r?\n[ \t]*---+[ \t]*page[ \t]*---+[ \t]*\r?\n|\f/gi);
}
export function bookContentFromPages(pages: string[]) { return pages.join('\n\n--- page ---\n\n'); }
export function plainDocument(text: string): BookNode {
  const content: BookNode[] = [];
  text.split(/\r?\n/).forEach((line, index) => {
    if (index) content.push({ type: 'hardBreak' });
    if (line) content.push({ type: 'text', text: line });
  });
  return { type: 'doc', content: [{ type: 'paragraph', content }] };
}
export function nodeText(node: BookNode): string {
  if (node.type === 'text') return node.text ?? '';
  if (node.type === 'hardBreak') return '\n';
  return (node.content ?? []).map(nodeText).join(['doc', 'listItem', 'bulletList', 'orderedList'].includes(node.type) ? '\n' : '');
}
export function pageText(page: BookPage) { return page.kind === 'plain' ? page.text : nodeText(page.doc).replace(/\n/g, page.newline ?? '\n'); }
export function bookPagesText(book: BookData) { return book.pages.map(pageText); }
export function readBookData(value: unknown): BookData | null {
  if (!value || typeof value !== 'object') return null;
  const book = value as BookData;
  if (book.version !== 1 || !/^#[\da-f]{6}$/i.test(book.coverColor) || !Array.isArray(book.pages) || !book.pages.length) return null;
  try {
    for (const page of book.pages) {
      if (page.kind === 'plain') { if (typeof page.text !== 'string') return null; }
      else if (page.kind === 'rich') validateNode(page.doc);
      else return null;
    }
    return book;
  } catch { return null; }
}
export function validateNode(node: BookNode, depth = 0): void {
  if (!node || depth > 40 || !['doc','paragraph','heading','bulletList','orderedList','listItem','text','hardBreak'].includes(node.type)) throw new Error('Unsupported book formatting.');
  if (node.type === 'text' && typeof node.text !== 'string') throw new Error('Invalid book text.');
  if (node.marks?.some((mark) => mark.type==='fontSize'
    ? !BOOK_FONT_SIZES.some(size=>size===mark.attrs?.size) || Object.keys(mark.attrs ?? {}).some(key=>key!=='size')
    : !['bold','italic','underline'].includes(mark.type) || mark.attrs!==undefined)) throw new Error('Unsupported text style.');
  if (node.attrs?.textAlign && !['left','center','right','justify'].includes(node.attrs.textAlign)) throw new Error('Unsupported alignment.');
  if (node.type === 'heading' && ![1,2,3].includes(node.attrs?.level ?? 0)) throw new Error('Unsupported heading.');
  for (const child of node.content ?? []) validateNode(child, depth + 1);
}
export function resolveBook(value: unknown, pages: string[] = ['']): BookData {
  return readBookData(value) ?? { version: 1, coverColor: DEFAULT_COVER, pages: (pages.length ? pages : ['']).map((text) => ({ kind: 'plain', text })) };
}
export function coverStyle(color = DEFAULT_COVER) {
  const safe = /^#[\da-f]{6}$/i.test(color) ? color : DEFAULT_COVER;
  const [r,g,b] = [1,3,5].map((offset) => parseInt(safe.slice(offset,offset+2),16) / 255);
  const luminance = (channel: number) => channel <= .04045 ? channel / 12.92 : ((channel+.055)/1.055)**2.4;
  const light = .2126*luminance(r)+.7152*luminance(g)+.0722*luminance(b) > .4;
  return { '--book-cover-color': safe, '--book-cover-ink': light ? '#21150b' : '#f3e5c7', '--book-cover-metal': light ? '#493017' : '#e8b765', '--book-title-backdrop': light ? '#ffffffc4' : 'transparent' } as React.CSSProperties;
}

export type PageBlock = { node: BookNode; depth: number; list?: 'bullet' | 'number'; number?: number; continuation?: boolean };
export function pageBlocks(page: BookPage): PageBlock[] {
  const blocks: PageBlock[] = [];
  function visit(node: BookNode, depth = 0, list?: 'bullet' | 'number', number?: number) {
    if (node.type === 'bulletList' || node.type === 'orderedList') {
      (node.content ?? []).forEach((item,index) => {
        (item.content ?? []).forEach((child,part) => visit(child, depth+1, part === 0 ? node.type === 'bulletList' ? 'bullet' : 'number' : undefined, (node.attrs?.start ?? 1)+index));
      });
    } else blocks.push({ node, depth, list, number });
  }
  for (const node of (page.kind === 'plain' ? plainDocument(page.text) : page.doc).content ?? []) visit(node);
  return blocks;
}
