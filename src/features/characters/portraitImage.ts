import sharp from 'sharp';
import { PORTRAIT_IMAGE_TYPES, PORTRAIT_INPUT_BYTES, PORTRAIT_INPUT_PIXELS, PORTRAIT_SIZE } from './portraitLimits';

export async function optimizeCharacterPortrait(file: File) {
  if (!file.size || file.size > PORTRAIT_INPUT_BYTES) throw new Error('Choose an image no larger than 3 MB.');
  if (!PORTRAIT_IMAGE_TYPES.some(type => type === file.type)) throw new Error('Choose a JPEG, PNG, or WebP image.');
  try {
    const image = sharp(Buffer.from(await file.arrayBuffer()), { limitInputPixels: PORTRAIT_INPUT_PIXELS, failOn: 'warning' });
    const { format } = await image.metadata();
    if (`image/${format}` !== file.type) throw new Error();
    const portrait = await image.rotate().resize(PORTRAIT_SIZE, PORTRAIT_SIZE, { fit: 'cover' })
      .flatten({ background: '#211b19' }).webp({ quality: 85 }).toBuffer();
    if (portrait.length > 262144) throw new Error();
    return portrait;
  } catch {
    throw new Error('This image could not be processed. Try a smaller JPEG, PNG, or WebP.');
  }
}
