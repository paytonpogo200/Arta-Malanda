import { Extension } from '@tiptap/react';
import { BOOK_LINE_SPACINGS } from '@/features/books/content';

export const LineSpacing = Extension.create({
  name:'lineSpacing',
  addGlobalAttributes() {
    return [{
      types:['paragraph','heading'],
      attributes:{lineSpacing:{
        default:null,
        parseHTML:element=>{
          const value=Number(element.getAttribute('data-book-spacing'));
          return BOOK_LINE_SPACINGS.find(spacing=>spacing===value)??null;
        },
        renderHTML:attributes=>attributes.lineSpacing == null ? {} : {'data-book-spacing':attributes.lineSpacing}
      }}
    }];
  }
});
