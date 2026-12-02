// Read actual browser glyph positions, normalized for presentation-only zoom.
// This is QA instrumentation, not application pagination or a production route.
export function bookLayoutSnapshot(root) {
  const style=getComputedStyle(root),origin=root.getBoundingClientRect();
  const width=parseFloat(style.width),height=parseFloat(style.height),step=width+parseFloat(style.columnGap),scale=origin.width/width;
  const count=Math.max(1,Math.round((root.scrollWidth-root.clientWidth)/step)+1);
  const columns=Array.from({length:count},()=>({text:'',glyphs:[]}));let lastColumn=0;
  const segmenter=new Intl.Segmenter('en',{granularity:'grapheme'});
  function append(text,column=lastColumn){lastColumn=Math.max(0,Math.min(count-1,column));columns[lastColumn].text+=text;}
  function visit(node){
    if(node.nodeType===Node.TEXT_NODE){
      for(const {segment,index}of segmenter.segment(node.textContent)){
        const range=document.createRange();range.setStart(node,index);range.setEnd(node,index+segment.length);
        const rect=[...range.getClientRects()].find(r=>r.height>0);
        const column=rect ? Math.floor((rect.left-origin.left)/scale/step+.001) : lastColumn;
        append(segment,column);
        if(rect && segment.trim())columns[lastColumn].glyphs.push({text:segment,x:(rect.left-origin.left)/scale-lastColumn*step,y:(rect.top-origin.top)/scale,width:rect.width/scale,height:rect.height/scale});
      }return;
    }
    if(node.nodeName==='BR'){
      if(!node.classList.contains('ProseMirror-trailingBreak') && !node.hasAttribute('data-book-caret'))append('\n');
      return;
    }
    const blocks=['DIV','UL','OL','LI'].includes(node.nodeName);
    [...node.childNodes].forEach((child,index)=>{if(blocks && index)append('\n');visit(child);});
  }
  visit(root);
  return {width,height,step,inkGutter:parseFloat(style.getPropertyValue('--book-ink-gutter')) || 0,columns};
}
