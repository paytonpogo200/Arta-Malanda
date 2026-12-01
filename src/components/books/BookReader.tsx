'use client';

import { BookOpen, ChevronLeft, ChevronRight } from 'lucide-react';
import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Button } from '@/components/ui/Button';
import { coverStyle, resolveBook, type BookData, type BookPage } from '@/features/books/content';
import { BookCanvas, BookDocument, BookPaper, useBookColumns } from './BookLayout';
import type { ColumnLayout } from '@/features/books/pagination';
export { pagesFromBookContent, bookContentFromPages } from '@/features/books/content';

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
function MeasureSource({page,index,onMeasure}:{page:BookPage;index:number;onMeasure:(index:number,revision:string,layout:ColumnLayout)=>void}) {
  const node=useRef<HTMLDivElement>(null);const revision=JSON.stringify(page);
  const {layout,ready}=useBookColumns(node,revision);
  const callback=useRef(onMeasure);useEffect(()=>{callback.current=onMeasure;},[onMeasure]);
  useEffect(()=>{if(ready)callback.current(index,revision,layout);},[index,layout,ready,revision]);
  return <div className="book-rich-text book-flow-columns" ref={node} lang="en"><BookDocument page={page}/></div>;
}
export function BookReader({ title, author, pages, bookData, spreadIndex, onSpreadChange, editableAction }: {
  title: string; author?: string; pages: string[]; bookData?: BookData | null; label?: string;
  spreadIndex: number; onSpreadChange: (index: number) => void; editableAction?: ReactNode;
}) {
  const source = JSON.stringify({ bookData,pages });
  const book = useMemo(() => { const saved=JSON.parse(source); return resolveBook(saved.bookData,saved.pages); },[source]);
  const [layouts,setLayouts]=useState<Record<number,{revision:string;value:ColumnLayout}>>({});
  const ready=book.pages.every((page,index)=>layouts[index]?.revision===JSON.stringify(page));
  const rendered=book.pages.flatMap((page,index)=>{
    const layout=layouts[index]?.revision===JSON.stringify(page) ? layouts[index].value : {count:1,occupied:[]};
    return Array.from({length:layout.count},(_,column)=>({source:index,column,blank:!layout.occupied.includes(column)}));
  });
  const spreadCount = Math.ceil((rendered.length+2)/2);
  const safe = Math.min(Math.max(0,spreadIndex),spreadCount-1);
  const start = safe===0 ? 0 : 1+(safe-1)*2;
  const back = safe===spreadCount-1;
  function pageView(index:number) {
    const page=rendered[index];
    return <BookPaper number={index+1} blank={!page || page.blank} source={page?.source} column={page?.column}>{page && <div className="book-rich-text book-flow-columns book-read-body" data-visible-column={page.column} style={{transform:`translateX(calc(-${page.column} * var(--book-page-width)))`}} lang="en"><BookDocument page={book.pages[page.source]}/></div>}</BookPaper>;
  }
  return <div className="book-reader" data-rendered-pages={rendered.length} aria-busy={!ready}>
    <div className="book-spread-shell"><BookCanvas><div className="book-spread">
      {safe===0 ? <BookCover title={title} author={author} color={book.coverColor} /> : pageView(start)}
      {back ? <BookCover title={title} color={book.coverColor} back /> : pageView(safe===0 ? 0 : start+1)}
    </div></BookCanvas></div>
    <div className="book-pagination"><Button type="button" disabled={safe===0} onClick={() => onSpreadChange(safe-1)} aria-label="Previous spread" title="Previous spread"><ChevronLeft size={18} /></Button><span>{back ? 'Back cover' : `Spread ${safe+1} / ${spreadCount}`}</span><Button type="button" disabled={back} onClick={() => onSpreadChange(safe+1)} aria-label="Next spread" title="Next spread"><ChevronRight size={18} /></Button></div>
    {editableAction && <div className="mt-3">{editableAction}</div>}
    <div className="book-measure" aria-hidden="true">{book.pages.map((page,index)=><MeasureSource key={index} page={page} index={index} onMeasure={(index,revision,value)=>setLayouts(current=>({...current,[index]:{revision,value}}))}/>)}</div>
  </div>;
}
