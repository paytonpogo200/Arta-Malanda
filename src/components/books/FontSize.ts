import { Mark, mergeAttributes } from '@tiptap/react';
import { BOOK_FONT_SIZES } from '@/features/books/content';

export const FontSize = Mark.create({
  name: 'fontSize',
  addAttributes() {
    return { size: { default: 3, parseHTML: element=>Number(element.getAttribute('data-book-size')), renderHTML: attributes=>({ 'data-book-size': attributes.size }) } };
  },
  parseHTML() {
    return BOOK_FONT_SIZES.map(size=>({ tag: `span[data-book-size="${size}"]` }));
  },
  renderHTML({ HTMLAttributes }) { return ['span',mergeAttributes(HTMLAttributes),0]; },
});
