'use client';

import { BookOpen, ChevronLeft, ChevronRight } from 'lucide-react';
import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { coverStyle, pageBlocks, resolveBook, type BookData, type BookNode, type PageBlock } from '@/features/books/content';
import { paginateBook, type RenderedBookPage } from '@/features/books/pagination';
export { pagesFromBookContent, bookContentFromPages } from '@/features/books/content';

function Inline({ node }: { node: BookNode }) {
  if (node.type==='hardBreak') return <br />;
  let content: ReactNode = node.text ?? '';
  for (const mark of node.marks ?? []) content = mark.type==='fontSize' ? <span data-book-size={mark.attrs?.size}>{content}</span> : mark.type==='bold' ? <strong>{content}</strong> : mark.type==='italic' ? <em>{content}</em> : <u>{content}</u>;
  return content;
}
function Block({ block }: { block: PageBlock }) {
  const children = (block.node.content ?? []).map((node,index) => <Inline key={index} node={node} />);
  const attrs = { style: { textAlign: block.node.attrs?.textAlign ?? 'left', marginLeft: block.depth ? `${Math.min(block.depth,4)*1.15}em` : undefined }, className: block.list && !block.continuation ? 'book-list-item' : undefined,
    'data-marker': block.list && !block.continuation ? block.list==='bullet' ? '\u2022' : `${block.number}.` : undefined };
  const content = children.length ? children : <br />;
  if (block.node.type==='heading') {
    if (block.node.attrs?.level===1) return <h1 {...attrs}>{content}</h1>;
    if (block.node.attrs?.level===2) return <h2 {...attrs}>{content}</h2>;
    return <h3 {...attrs}>{content}</h3>;
  }
  return <p {...attrs}>{content}</p>;
}
export function BookCover({ title, author, color, back = false }: { title: string; author?: string; color?: string; back?: boolean }) {
  const displayTitle = title || 'Untitled Book';
  const size = displayTitle.length>80 ? 'book-title-small' : displayTitle.length>40 ? 'book-title-medium' : '';
  const titleNode=useRef<HTMLHeadingElement>(null);
  const [fontSize,setFontSize]=useState<number>();
  useEffect(()=>{
    const node=titleNode.current;
    if(!node || back)return;
    let live=true;
    const context=document.createElement('canvas').getContext('2d');
    if(!context)return;
    function fit(){
      if(!live || !node || !context)return;
      const rootSize=parseFloat(getComputedStyle(document.documentElement).fontSize);
      const style=getComputedStyle(node);const width=Math.max(1,node.clientWidth-2);
      const words=displayTitle.split(/\s+/);let pixels=rootSize*(displayTitle.length>80 ? 1.45 : displayTitle.length>40 ? 2 : 2.75);
      for(;pixels>12;pixels-=.5){
        context.font=`${style.fontWeight} ${pixels}px ${style.fontFamily}`;
        let lines=1,line='';
        for(const word of words){const next=line ? `${line} ${word}` : word;if(line && context.measureText(next).width>width){lines++;line=word;}else line=next;}
        if(Math.max(...words.map(word=>context.measureText(word).width))<=width && lines*pixels*1.08<=rootSize*11)break;
      }
      setFontSize(pixels);
    }
    const resize=new ResizeObserver(fit);resize.observe(node.parentElement!);void document.fonts.ready.then(fit);fit();
    return()=>{live=false;resize.disconnect();};
  },[back,displayTitle]);
  return <div className={`book-cover-page ${back ? 'book-back-cover' : ''}`} style={coverStyle(color)} aria-label={back ? 'Back cover' : 'Front cover'}>
    <div className="book-cover-spine" /><div className="book-cover-corner book-cover-corner-top" /><div className="book-cover-corner book-cover-corner-bottom" />
    <div className="book-cover-ornament" aria-hidden="true"><BookOpen size={32} /></div>
    {!back && <div className="book-cover-title-panel"><p className="book-cover-kicker">Bound Volume</p><h4 ref={titleNode} style={{fontSize}} className={`book-cover-title ${size}`}>{displayTitle}</h4>{author && <p className="book-cover-author">By {author}</p>}</div>}
  </div>;
}
function BookPageView({ page, number }: { page?: RenderedBookPage; number: number }) {
  const blank = !page || !page.blocks.some((block) => (block.node.content ?? []).some((node) => node.type==='text' && node.text?.trim()));
  return <article className="book-page" data-source-page={page?.source} aria-label={blank ? 'Empty page' : `Page ${number}`}><div className="book-page-content"><div className="book-rich-text book-read-body" lang="en">{page?.blocks.map((block,index) => <Block key={index} block={block} />)}</div>{!blank && <p className="book-page-number">{number}</p>}</div></article>;
}
export function BookReader({ title, author, pages, bookData, spreadIndex, onSpreadChange, editableAction }: {
  title: string; author?: string; pages: string[]; bookData?: BookData | null; label?: string;
  spreadIndex: number; onSpreadChange: (index: number) => void; editableAction?: ReactNode;
}) {
  const source = JSON.stringify({ bookData,pages });
  const book = useMemo(() => { const saved=JSON.parse(source); return resolveBook(saved.bookData,saved.pages); },[source]);
  const shell = useRef<HTMLDivElement>(null); const measuring = useRef<HTMLDivElement>(null);
  const [layout,setLayout] = useState<{ source: string; pages: RenderedBookPage[] }>({ source: '',pages: [] });
  const ready = layout.source===source;
  const rendered = ready ? layout.pages : book.pages.map((page,source) => ({ source,blocks: pageBlocks(page) }));
  useEffect(() => {
    const host = shell.current, measure = measuring.current;
    if (!host || !measure) return;
    let live = true; let fontsReady = false; let timer: ReturnType<typeof setTimeout>;
    function update() {
      if (!live || !fontsReady || !host || !measure) return;
      const body = host.querySelector<HTMLElement>('.book-read-body');
      if (!body?.clientWidth) return;
      measure.style.width = `${Math.max(1,Math.floor(body.getBoundingClientRect().width)-1)}px`;
      const height = parseFloat(getComputedStyle(body).height);
      setLayout({ source,pages: paginateBook(book,measure,height) });
    }
    const resize = new ResizeObserver(() => { clearTimeout(timer); timer=setTimeout(update,60); });
    resize.observe(host); void document.fonts.ready.then(() => { fontsReady=true; update(); });
    return () => { live=false; clearTimeout(timer); resize.disconnect(); };
  },[book,source]);
  const spreadCount = Math.ceil((rendered.length+2)/2);
  const safe = Math.min(Math.max(0,spreadIndex),spreadCount-1);
  const start = safe===0 ? 0 : 1+(safe-1)*2;
  const back = safe===spreadCount-1;
  return <div className="book-reader" data-rendered-pages={rendered.length} aria-busy={!ready}>
    <div className="book-spread-shell" ref={shell}><div className="book-spread">
      {safe===0 ? <BookCover title={title} author={author} color={book.coverColor} /> : <BookPageView page={rendered[start]} number={start+1} />}
      {back ? <BookCover title={title} color={book.coverColor} back /> : <BookPageView page={rendered[safe===0 ? 0 : start+1]} number={safe===0 ? 1 : start+2} />}
    </div></div>
    <div className="book-pagination"><Button type="button" disabled={safe===0} onClick={() => onSpreadChange(safe-1)} aria-label="Previous spread" title="Previous spread"><ChevronLeft size={18} /></Button><span>{back ? 'Back cover' : `Spread ${safe+1} / ${spreadCount}`}</span><Button type="button" disabled={back} onClick={() => onSpreadChange(safe+1)} aria-label="Next spread" title="Next spread"><ChevronRight size={18} /></Button></div>
    {editableAction && <div className="mt-3">{editableAction}</div>}
    <div className="book-rich-text book-measure" ref={measuring} aria-hidden="true" lang="en" />
  </div>;
}
