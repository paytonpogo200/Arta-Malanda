'use client';

import { useRef, useState } from 'react';

function fitArtwork(source: HTMLImageElement, target: HTMLCanvasElement) {
  const width = source.naturalWidth;
  const height = source.naturalHeight;
  if (!width || !height) return false;
  const sample = document.createElement('canvas');
  sample.width = width;
  sample.height = height;
  const reader = sample.getContext('2d', { willReadFrequently: true });
  const painter = target.getContext('2d');
  if (!reader || !painter) return false;

  reader.drawImage(source, 0, 0);
  const { data } = reader.getImageData(0, 0, width, height);
  let left = width, top = height, right = 0, bottom = 0;
  // Ignore nearly invisible edge specks; retain a gutter for soft artwork edges.
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      if (data[(y * width + x) * 4 + 3] < 8) continue;
      left = Math.min(left, x);
      right = Math.max(right, x + 1);
      top = Math.min(top, y);
      bottom = Math.max(bottom, y + 1);
    }
  }
  if (right <= left || bottom <= top) return false;
  const gutter = Math.ceil(Math.max(width, height) * 0.025);
  left = Math.max(0, left - gutter);
  top = Math.max(0, top - gutter);
  right = Math.min(width, right + gutter);
  bottom = Math.min(height, bottom + gutter);
  if (right - left === width && bottom - top === height) return false;

  target.width = right - left;
  target.height = bottom - top;
  painter.drawImage(source, left, top, target.width, target.height, 0, 0, target.width, target.height);
  return true;
}

export function PlotPortrait({ src }: { src: string }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [fitted, setFitted] = useState(false);
  return <>
    {/* eslint-disable-next-line @next/next/no-img-element -- Authenticated artwork is resized on upload. */}
    <img src={src} alt="Portrait of The Plot" hidden={fitted} onLoad={event => {
      try {
        if (canvas.current) setFitted(fitArtwork(event.currentTarget, canvas.current));
      } catch {
        // If pixel access fails, still show the original image at its native aspect ratio.
      }
    }} />
    <canvas ref={canvas} hidden={!fitted} role="img" aria-label="Portrait of The Plot" />
  </>;
}
