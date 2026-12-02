'use client';

import { useState, type ReactNode } from 'react';
import { UserRound } from 'lucide-react';
import type { Character } from '@/lib/types';

export function CharacterAvatar({ character, className, fallback }: {
  character: Pick<Character, 'id' | 'tokenColor' | 'portraitRevision'>;
  className: string;
  fallback?: ReactNode;
}) {
  const [failedUrl, setFailedUrl] = useState('');
  const url = character.portraitRevision
    ? `/api/characters/${encodeURIComponent(character.id)}/portrait?v=${encodeURIComponent(character.portraitRevision)}` : '';
  return (
    <span className={`relative grid shrink-0 place-items-center overflow-hidden rounded-full border border-white/20 ${className}`} style={{ background: character.tokenColor }} aria-hidden="true">
      {url && url !== failedUrl ? (
        // eslint-disable-next-line @next/next/no-img-element -- Already optimized; this URL requires the viewer's session.
        <img src={url} alt="" className="absolute inset-0 h-full w-full object-cover" onError={() => setFailedUrl(url)} />
      ) : fallback ?? <UserRound size={19} />}
    </span>
  );
}
