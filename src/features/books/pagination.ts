export type ColumnLayout = { count: number; occupied: number[] };

// Native columns flow the actual document without splitting stored text.
export function measureBookColumns(element: HTMLElement): ColumnLayout {
  const style=getComputedStyle(element);
  const step=parseFloat(style.width)+parseFloat(style.columnGap);
  const count=Math.max(1,Math.round((element.scrollWidth-element.clientWidth)/step)+1);
  const occupied=new Set<number>();
  const origin=element.getBoundingClientRect();
  const scale=origin.width/parseFloat(style.width);
  const walker=document.createTreeWalker(element,NodeFilter.SHOW_TEXT);
  for(let text=walker.nextNode();text;text=walker.nextNode()) {
    if(!text.textContent?.trim())continue;
    const range=document.createRange();range.selectNodeContents(text);
    for(const rect of range.getClientRects()) {
      const column=Math.floor((rect.left-origin.left)/scale/step+.001);
      if(rect.width && column>=0 && column<count)occupied.add(column);
    }
  }
  return {count,occupied:[...occupied].sort((a,b)=>a-b)};
}
