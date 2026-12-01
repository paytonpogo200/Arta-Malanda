'use client';

import { ChevronLeft, ChevronRight, Maximize2, Minimize2 } from 'lucide-react';
import { memo, useEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { editableDocument, type BookNode, type BookPage } from '@/features/books/content';
import { measureBookColumns, type ColumnLayout } from '@/features/books/pagination';

export function pageDocument(page: BookPage) { return page.kind==='plain' ? editableDocument(page.text) : page.doc; }

function Inline({node}:{node:BookNode}) {
  if(node.type==='hardBreak')return <br />;
  let text:ReactNode=node.text ?? '';
  for(const mark of node.marks ?? [])text=mark.type==='fontSize' ? <span data-book-size={mark.attrs?.size}>{text}</span> : mark.type==='bold' ? <strong>{text}</strong> : mark.type==='italic' ? <em>{text}</em> : <u>{text}</u>;
  return text;
}
function Block({node}:{node:BookNode}) {
  const children=node.content ?? [];
  const inline=children.map((child,index)=><Inline key={index} node={child} />);
  // Match ProseMirror's empty/terminal-hard-break caret line in read mode too.
  if(!children.length || children.at(-1)?.type==='hardBreak')inline.push(<br key="trailing" data-book-caret="true" />);
  const formatting={style:{textAlign:node.attrs?.textAlign ?? 'left'},'data-book-spacing':node.attrs?.lineSpacing};
  if(node.type==='paragraph')return <p {...formatting}>{inline}</p>;
  if(node.type==='heading')return node.attrs?.level===1 ? <h1 {...formatting}>{inline}</h1> : node.attrs?.level===2 ? <h2 {...formatting}>{inline}</h2> : <h3 {...formatting}>{inline}</h3>;
  const blocks=children.map((child,index)=><Block key={index} node={child} />);
  if(node.type==='bulletList')return <ul>{blocks}</ul>;
  if(node.type==='orderedList')return <ol start={node.attrs?.start ?? 1}>{blocks}</ol>;
  return <li>{blocks}</li>;
}
export const BookDocument=memo(function BookDocument({page}:{page:BookPage}) { return pageDocument(page).content?.map((node,index)=><Block key={index} node={node} />); });

export function useBookColumns(ref:RefObject<HTMLElement | null>,revision:string) {
  const [layout,setLayout]=useState<{revision:string; value:ColumnLayout}>({revision:'',value:{count:1,occupied:[]}});
  useEffect(()=>{
    const node=ref.current;if(!node)return;
    let live=true;let ready=false;let timer:ReturnType<typeof setTimeout>;
    const measure=()=>{if(live && ready)setLayout({revision,value:measureBookColumns(node)});};
    const resize=new ResizeObserver(()=>{clearTimeout(timer);timer=setTimeout(measure,40);});resize.observe(node);
    void document.fonts.ready.then(()=>{if(!live)return;ready=true;clearTimeout(timer);timer=setTimeout(measure,50);});
    return()=>{live=false;clearTimeout(timer);resize.disconnect();};
  },[ref,revision]);
  return {layout:layout.value,ready:layout.revision===revision};
}

export function BookPaper({children,number,blank=false,source,column}:{children?:ReactNode;number:number;blank?:boolean;source?:number;column?:number}) {
  return <article className="book-page" data-source-page={source} data-column={column} aria-label={blank ? 'Empty page' : `Page ${number}`}><div className="book-page-content"><div className="book-column-window">{children}</div>{!blank && <p className="book-page-number">{number}</p>}</div></article>;
}

// Scale only the presentation, never the page's text wrapping dimensions.
export function BookCanvas({children,revision=''}:{children:ReactNode;revision?:string}) {
  const viewport=useRef<HTMLDivElement>(null),canvas=useRef<HTMLDivElement>(null);
  const [actual,setActual]=useState(false);
  const [size,setSize]=useState({scale:1,width:0,height:0});
  const [scroll,setScroll]=useState({left:0,max:0});
  useEffect(()=>{
    const host=viewport.current,node=canvas.current;if(!host || !node)return;
    const fit=()=>{
      const page=node.querySelector<HTMLElement>('.book-page,.book-cover-page')?.offsetWidth ?? node.offsetWidth;
      const visible=window.matchMedia('(max-width: 640px)').matches ? 1 : 2;
      const scale=actual ? 1 : Math.min(1,host.clientWidth/(page*visible));
      setSize({scale,width:node.offsetWidth*scale,height:node.offsetHeight*scale});
    };
    const resize=new ResizeObserver(fit);resize.observe(host);resize.observe(node);fit();return()=>resize.disconnect();
  },[actual,revision]);
  useEffect(()=>{
    const host=viewport.current;if(!host)return;
    const update=()=>setScroll({left:host.scrollLeft,max:Math.max(0,host.scrollWidth-host.clientWidth)});
    host.addEventListener('scroll',update,{passive:true});update();return()=>host.removeEventListener('scroll',update);
  },[size]);
  function move(direction:number){
    const host=viewport.current;if(!host)return;
    const page=canvas.current?.querySelector<HTMLElement>('.book-page,.book-cover-page')?.offsetWidth ?? host.clientWidth;
    const step=page*size.scale*Math.max(1,Math.floor(host.clientWidth/(page*size.scale)));
    host.scrollTo({left:Math.max(0,Math.round(host.scrollLeft/step+direction)*step),behavior:'smooth'});
  }
  return <div className="book-canvas"><div className="book-canvas-tools">{scroll.max>1 && <><button type="button" title="Pan to previous pages" aria-label="Pan to previous pages" disabled={scroll.left<1} onClick={()=>move(-1)}><ChevronLeft size={16}/></button><button type="button" title="Pan to next pages" aria-label="Pan to next pages" disabled={scroll.left>=scroll.max-1} onClick={()=>move(1)}><ChevronRight size={16}/></button></>}<button type="button" title={actual ? 'Fit pages' : 'Actual page size'} aria-label={actual ? 'Fit pages' : 'Actual page size'} aria-pressed={actual} onClick={()=>setActual(!actual)}>{actual ? <Minimize2 size={16}/> : <Maximize2 size={16}/>}</button></div><div className="book-canvas-viewport" ref={viewport}><div className="book-canvas-stage" style={size.width ? {width:size.width,height:size.height} : undefined}><div ref={canvas} className="book-canvas-content" style={{transform:`scale(${size.scale})`,position:size.width ? 'absolute' : 'relative'}}>{children}</div></div></div></div>;
}
