import { Extension } from '@tiptap/react';
import { isBookLineSpacing } from '@/features/books/content';

export const LineSpacing = Extension.create({
  name:'lineSpacing',
  addGlobalAttributes() {
    return [{
      types:['paragraph','heading'],
      attributes:{lineSpacing:{
        default:null,
        parseHTML:element=>{
          const raw=element.getAttribute('data-book-spacing');
          const value=raw && /^[1-5]$/.test(raw) ? Number(raw) : raw;
          return isBookLineSpacing(value) ? value : null;
        },
        renderHTML:attributes=>attributes.lineSpacing == null ? {} : {'data-book-spacing':attributes.lineSpacing}
      }}
    }];
  }
});
