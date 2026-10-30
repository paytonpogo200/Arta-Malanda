'use client';

import { useEffect, useRef, type ReactNode } from 'react';
import { Modal } from '@/components/ui/Modal';

export function ScheduleDialog({ title, children, onClose }: { title: string; children: ReactNode; onClose: () => void }) {
  const content = useRef<HTMLDivElement>(null);
  const close = useRef(onClose);
  useEffect(() => { close.current = onClose; }, [onClose]);
  useEffect(() => {
    const dialog = content.current?.closest<HTMLElement>('[role="dialog"]');
    if (!dialog) return;
    dialog.setAttribute('aria-label', title);
    const previous = document.activeElement as HTMLElement | null;
    const focusable = () => [...dialog.querySelectorAll<HTMLElement>('button:not(:disabled),a[href],input:not(:disabled),select:not(:disabled),textarea:not(:disabled),[tabindex="0"]')].filter((node) => node.getClientRects().length > 0);
    (dialog.querySelector<HTMLElement>('input,select,textarea') ?? focusable()[0])?.focus();
    function keydown(event: KeyboardEvent) {
      if ([...document.querySelectorAll('[role="dialog"]')].at(-1) !== dialog) return;
      if (event.key === 'Escape') { event.preventDefault(); close.current(); }
      if (event.key !== 'Tab') return;
      const items = focusable(); const first = items[0]; const last = items.at(-1);
      if (!first || !last) return;
      if (!dialog!.contains(document.activeElement)) { event.preventDefault(); (event.shiftKey ? last : first).focus(); }
      else if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
    }
    document.addEventListener('keydown', keydown);
    return () => { document.removeEventListener('keydown', keydown); if (previous?.isConnected) previous.focus(); };
  }, [title]);
  return <Modal title={title} onClose={onClose}><div ref={content}>{children}</div></Modal>;
}
