'use client';

import { X } from 'lucide-react';
import { createPortal } from 'react-dom';
import { useId, type ReactNode } from 'react';
import { Button } from '@/components/ui/Button';

export function Modal({ title, children, onClose, size = 'default', footer }: { title?: string; children: ReactNode; onClose: () => void; size?: 'default' | 'wide' | 'journal'; footer?: ReactNode }) {
  const label = useId();
  if (typeof document === 'undefined') return null;

  const widthClass = size === 'journal' ? 'max-w-[92rem]' : size === 'wide' ? 'max-w-[72rem]' : 'max-w-[42rem]';

  return createPortal(
    <div className={size === 'journal' ? 'modal-backdrop modal-backdrop--journal' : 'modal-backdrop'} role="dialog" aria-modal="true" aria-labelledby={title ? label : undefined}>
      <section className={`modal-panel surface flex w-full min-w-0 max-h-[calc(100dvh-var(--bottom-nav-space)-1rem)] ${widthClass} flex-col overflow-hidden rounded-2xl p-4`}>
        <div className="mb-4 flex shrink-0 items-start justify-between gap-3">
          {title ? <h3 id={label} className="min-w-0 break-words text-2xl font-black">{title}</h3> : <span />}
          <Button variant="ghost" className="p-2" onClick={onClose} aria-label="Close">
            <X size={18} />
          </Button>
        </div>
        <div className="modal-body thin-scrollbar min-h-0 flex-1 overflow-y-auto pr-1">
          {children}
        </div>
        {footer && <div className="mt-3 shrink-0 border-t border-[var(--line)] pt-3">{footer}</div>}
      </section>
    </div>,
    document.body
  );
}
