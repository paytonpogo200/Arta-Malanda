import { pageBlocks, type BookData, type BookNode, type PageBlock } from './content';

export type RenderedBookPage = { source: number; blocks: PageBlock[] };
function inlineAtoms(nodes: BookNode[]) {
  const segmenter = new Intl.Segmenter('en', { granularity: 'grapheme' });
  return nodes.flatMap((node) => node.type === 'text'
    ? [...segmenter.segment(node.text ?? '')].map(({ segment }) => ({ ...node, text: segment }))
    : [node]);
}
function compact(nodes: BookNode[]) {
  const output: BookNode[] = [];
  for (const node of nodes) {
    const previous = output.at(-1);
    if (node.type==='text' && previous?.type==='text' && JSON.stringify(previous.marks)===JSON.stringify(node.marks)) previous.text = (previous.text ?? '')+node.text;
    else output.push({ ...node });
  }
  return output;
}
export function blockElement(block: PageBlock) {
  const node = block.node;
  const element = document.createElement(node.type==='heading' ? `h${node.attrs?.level ?? 1}` : 'p');
  element.style.textAlign = node.attrs?.textAlign ?? 'left';
  if (block.depth) element.style.marginLeft = `${Math.min(block.depth,4)*1.15}em`;
  if (block.list && !block.continuation) {
    element.classList.add('book-list-item');
    element.dataset.marker = block.list==='bullet' ? '\u2022' : `${block.number}.`;
  }
  for (const child of node.content ?? []) {
    if (child.type==='hardBreak') { element.append(document.createElement('br')); continue; }
    let text: Node = document.createTextNode(child.text ?? '');
    for (const mark of child.marks ?? []) {
      const wrapper = document.createElement(mark.type==='fontSize' ? 'span' : mark.type==='bold' ? 'strong' : mark.type==='italic' ? 'em' : 'u');
      if(mark.type==='fontSize') wrapper.dataset.bookSize=String(mark.attrs?.size);
      wrapper.append(text); text = wrapper;
    }
    element.append(text);
  }
  if (!element.childNodes.length) element.append(document.createElement('br'));
  return element;
}

// Measure the same typography used by the reader. Stored pages remain immutable;
// continuations are presentation-only and never written back to a book.
export function paginateBook(book: BookData, measure: HTMLElement, height: number): RenderedBookPage[] {
  const result: RenderedBookPage[] = [];
  const fits = (blocks: PageBlock[]) => {
    measure.replaceChildren(...blocks.map(blockElement));
    return measure.getBoundingClientRect().height <= height + .25;
  };
  book.pages.forEach((page, source) => {
    let current: PageBlock[] = [];
    const flush = () => { result.push({ source, blocks: current }); current = []; };
    const pending = pageBlocks(page);
    while (pending.length) {
      const block = pending.shift()!;
      const next = pending[0];
      // Keep a heading with the first word of its following paragraph when possible.
      const nextAtoms = next ? inlineAtoms(next.node.content ?? []) : [];
      const firstWordEnd = nextAtoms.findIndex((atom,index) => index>0 && (atom.type==='hardBreak' || /\s/.test(atom.text ?? '')));
      const headingPair = block.node.type==='heading' && next
        ? [block, { ...next, node: { ...next.node,content: compact(nextAtoms.slice(0,Math.max(1,firstWordEnd))) } }] : null;
      if (current.length && headingPair && !fits([...current,...headingPair]) && fits(headingPair)) flush();
      if (fits([...current,block])) { current.push(block); continue; }
      const atoms = inlineAtoms(block.node.content ?? []);
      let low = 0, high = atoms.length;
      while (low < high) {
        const middle = Math.ceil((low+high)/2);
        if (fits([...current,{ ...block,node: { ...block.node,content: compact(atoms.slice(0,middle)) } }])) low = middle;
        else high = middle-1;
      }
      if (!low && current.length) { flush(); pending.unshift(block); continue; }
      if (!low) low = Math.min(1,atoms.length);
      // Prefer a real word boundary; an oversized unbroken word may continue at a grapheme.
      let end = low;
      if (low < atoms.length) {
        for (let i=low-1;i>=Math.floor(low*.6);i--) if (atoms[i].type==='hardBreak' || /\s/.test(atoms[i].text ?? '')) { end=i+1; break; }
      }
      current.push({ ...block,node: { ...block.node,content: compact(atoms.slice(0,end)) } });
      if (end < atoms.length) pending.unshift({ ...block,continuation: true,node: { ...block.node,content: compact(atoms.slice(end)) } });
      flush();
    }
    if (current.length || result.at(-1)?.source !== source) flush();
  });
  measure.replaceChildren();
  return result;
}
