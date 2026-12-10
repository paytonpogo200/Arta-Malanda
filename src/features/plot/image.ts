import sharp from 'sharp';
import { PORTRAIT_IMAGE_TYPES, PORTRAIT_INPUT_BYTES, PORTRAIT_INPUT_PIXELS } from '@/features/characters/portraitLimits';

export type PlotImageKind = 'icon' | 'portrait';

export async function optimizePlotImage(file: File, kind: PlotImageKind) {
  if (!file.size || file.size > PORTRAIT_INPUT_BYTES || !PORTRAIT_IMAGE_TYPES.some(type => type === file.type)) {
    throw new Error('Choose a JPEG, PNG, or WebP no larger than 3 MB.');
  }
  const limit = kind === 'icon' ? 192 : 960;
  const source = sharp(Buffer.from(await file.arrayBuffer()), { limitInputPixels: PORTRAIT_INPUT_PIXELS, failOn: 'warning' });
  const meta = await source.metadata();
  if (`image/${meta.format}` !== file.type) throw new Error('The image format does not match its file type.');
  const resized = source.rotate().resize(limit, limit, { fit: 'inside', withoutEnlargement: true });
  let bytes = await resized.clone().webp({ quality: 88, alphaQuality: 100 }).toBuffer();
  if (bytes.length > 786432) bytes = await resized.webp({ quality: 72, alphaQuality: 100 }).toBuffer();
  if (bytes.length > 786432) throw new Error('This image is too detailed. Try a smaller one.');
  return bytes;
}
