'use client';

import { useEffect, useRef, useState } from 'react';
import { EditorContent, useEditor } from '@tiptap/react';
import StarterKit from '@tiptap/starter-kit';
import TextAlign from '@tiptap/extension-text-align';
import { FontSize } from './FontSize';
import { AlignCenter, AlignJustify, AlignLeft, AlignRight, Bold, Check, Eraser, Italic, List, ListOrdered, Plus, Redo2, Trash2, Underline, Undo2 } from 'lucide-react';
import { Button } from '@/components/ui/Button';
import { BOOK_FONT_SIZES, COVER_PRESETS, clearBookDraft, editableDocument, pageText, readBookData, type BookData, type BookNode, type BookPage } from '@/features/books/content';

function PageEditor({ page, index, onChange, autoFocus }: { page: BookPage; index: number; onChange: (page: BookPage) => void; autoFocus: boolean }) {
  const callback = useRef(onChange); const original = useRef(page);
  useEffect(() => { callback.current = onChange; }, [onChange]);
  const editor = useEditor({
    immediatelyRender: false,
    shouldRerenderOnTransaction: true,
    autofocus: autoFocus ? 'start' : false,
    extensions: [StarterKit.configure({ heading: { levels: [1,2,3] }, blockquote: false, code: false, codeBlock: false, horizontalRule: false, strike: false, link: false, trailingNode: false }), TextAlign.configure({ types: ['heading','paragraph'],defaultAlignment: 'left' }), FontSize],
    content: page.kind === 'plain' ? editableDocument(page.text) : page.doc,
    editorProps: { attributes: { class: 'book-rich-text book-editor-content', 'aria-label': `Page ${index+1} text`, role: 'textbox', 'aria-multiline': 'true', lang: 'en' } },
    onUpdate: ({ editor: current }) => callback.current({ kind: 'rich', doc: current.getJSON() as BookNode, newline: pageText(original.current).includes('\r\n') ? '\r\n' : '\n' }),
  });
  if (!editor) return <div className="book-editor-content" aria-busy="true" />;
  const tools = [
    { name: 'Bold', icon: Bold, active: editor.isActive('bold'), run: () => editor.chain().focus().toggleBold().run() },
    { name: 'Italic', icon: Italic, active: editor.isActive('italic'), run: () => editor.chain().focus().toggleItalic().run() },
    { name: 'Underline', icon: Underline, active: editor.isActive('underline'), run: () => editor.chain().focus().toggleUnderline().run() },
    ...[{ name: 'Align left', icon: AlignLeft, value: 'left' },{ name: 'Align center', icon: AlignCenter, value: 'center' },{ name: 'Align right', icon: AlignRight, value: 'right' },{ name: 'Justify', icon: AlignJustify, value: 'justify' }].map((tool) => ({ ...tool, active: editor.isActive({ textAlign: tool.value }), run: () => editor.chain().focus().setTextAlign(tool.value).run() })),
    { name: 'Bullet list', icon: List, active: editor.isActive('bulletList'), run: () => editor.chain().focus().toggleBulletList().run() },
    { name: 'Numbered list', icon: ListOrdered, active: editor.isActive('orderedList'), run: () => editor.chain().focus().toggleOrderedList().run() },
    { name: 'Undo', icon: Undo2, disabled: !editor.can().undo(), run: () => editor.chain().focus().undo().run() },
    { name: 'Redo', icon: Redo2, disabled: !editor.can().redo(), run: () => editor.chain().focus().redo().run() },
    { name: 'Clear formatting', icon: Eraser, run: () => editor.chain().focus().unsetAllMarks().clearNodes().unsetTextAlign().run() },
  ];
  return <div className="book-writing-page"><div className="book-format-toolbar" role="toolbar" aria-label={`Page ${index+1} formatting`}>
    <select aria-label={`Page ${index+1} text style`} value={[1,2,3].find((level) => editor.isActive('heading',{ level })) ?? 0} onChange={(event) => {
      const level = Number(event.target.value); if (level) editor.chain().focus().setHeading({ level: level as 1|2|3 }).run(); else editor.chain().focus().setParagraph().run();
    }}><option value={0}>Paragraph</option><option value={1}>Heading 1</option><option value={2}>Heading 2</option><option value={3}>Heading 3</option></select>
    <label className="book-font-size">Font Size<select aria-label={`Page ${index+1} font size`} value={editor.getAttributes('fontSize').size ?? 3} onChange={event=>{
      const size=Number(event.target.value);
      if(size===3) editor.chain().focus().unsetMark('fontSize').run();
      else editor.chain().focus().setMark('fontSize',{size}).run();
    }}>{BOOK_FONT_SIZES.map(size=><option key={size} value={size}>{size}</option>)}</select></label>
    {tools.map(({ name, icon: Icon, run, ...tool }) => <button key={name} type="button" title={name} aria-label={name} aria-pressed={'active' in tool ? tool.active : undefined} disabled={'disabled' in tool ? tool.disabled : false} onMouseDown={(event) => event.preventDefault()} onClick={run}><Icon size={17} /></button>)}
  </div><EditorContent editor={editor} /></div>;
}

export function BookEditor({ value, onChange, draftKey, coverEditable = true }: { value: BookData; onChange: (book: BookData) => void; draftKey?: string; coverEditable?: boolean }) {
  const [ids, setIds] = useState(() => value.pages.map((_,index) => index));
  const nextId = useRef(value.pages.length);
  const [remove, setRemove] = useState<number | null>(null);
  const [recovery, setRecovery] = useState<BookData | null>(null);
  const [generation, setGeneration] = useState(0);
  const [focusedId,setFocusedId] = useState<number | null>(null);
  const dirty = useRef(false);
  useEffect(() => {
    if (!draftKey) return;
    try { const saved = readBookData(JSON.parse(localStorage.getItem(draftKey) ?? 'null')); if (saved && JSON.stringify(saved)!==JSON.stringify(value)) setRecovery(saved); } catch { /* Local recovery is optional. */ }
    // Read only on editor entry; new input must not replace itself with a stored draft.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [draftKey]);
  useEffect(() => {
    const leave = (event: BeforeUnloadEvent) => { if (dirty.current) event.preventDefault(); };
    window.addEventListener('beforeunload',leave); return () => window.removeEventListener('beforeunload',leave);
  }, []);
  function update(next: BookData) {
    dirty.current = true;
    if (draftKey) try { localStorage.setItem(draftKey,JSON.stringify(next)); } catch { /* Keep the live editor intact if storage is full. */ }
    onChange(next);
  }
  function append() { const id=nextId.current++;setFocusedId(id);setIds([...ids,id]); update({ ...value,pages: [...value.pages,{ kind: 'plain',text: '' }] }); }
  return <div className="book-editor">
    {recovery && <div className="book-draft-recovery" role="status"><span>An unsaved book draft is available.</span><Button type="button" onClick={() => { setIds(recovery.pages.map(() => nextId.current++)); setGeneration((current) => current+1); update(recovery); setRecovery(null); }}>Restore Draft</Button><Button type="button" onClick={() => { setRecovery(null); clearBookDraft(draftKey); }}>Keep Saved Book</Button></div>}
    {coverEditable && <fieldset className="book-cover-picker"><legend>Cover color</legend><div className="book-color-swatches">{COVER_PRESETS.map(([name,color]) => <button key={color} type="button" title={name} aria-label={`${name} cover`} aria-pressed={value.coverColor.toLowerCase()===color} style={{ backgroundColor: color }} onClick={() => update({ ...value,coverColor: color })}>{value.coverColor.toLowerCase()===color && <Check size={15} />}</button>)}<label title="Custom cover color"><span className="sr-only">Custom cover color</span><input type="color" aria-label="Custom cover color" value={value.coverColor} onChange={(event) => update({ ...value,coverColor: event.target.value })} /></label></div></fieldset>}
    <div className="book-editor-pages">{value.pages.map((page,index) => <section key={`${generation}:${ids[index]}`} className="book-editor-page"><header><h4>Page {index+1}</h4>{value.pages.length>1 && <button type="button" title={`Remove page ${index+1}`} aria-label={`Remove page ${index+1}`} onClick={() => setRemove(index)}><Trash2 size={16} /></button>}</header><PageEditor page={page} index={index} autoFocus={ids[index]===focusedId} onChange={(updated) => update({ ...value,pages: value.pages.map((old,i) => i===index ? updated : old) })} /></section>)}</div>
    {remove!==null && <div className="book-remove-confirm" role="alert"><p>Remove page {remove+1} and its contents?</p><Button type="button" onClick={() => setRemove(null)}>Keep Page</Button><Button type="button" variant="danger" onClick={() => { setIds(ids.filter((_,i) => i!==remove)); update({ ...value,pages: value.pages.filter((_,i) => i!==remove) }); setRemove(null); }}>Remove Page</Button></div>}
    <div className="book-editor-footer"><Button type="button" onClick={append}><Plus size={16} /> Add Page</Button><span>{value.pages.length} pages</span></div>
  </div>;
}
