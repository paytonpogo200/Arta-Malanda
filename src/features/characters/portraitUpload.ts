import { PORTRAIT_IMAGE_TYPES, PORTRAIT_INPUT_BYTES, PORTRAIT_INPUT_PIXELS, PORTRAIT_SIZE } from './portraitLimits';

export async function preparePortraitUpload(file: File, preview: HTMLImageElement): Promise<File> {
  const { naturalWidth: width, naturalHeight: height } = preview;
  if (file.size <= PORTRAIT_INPUT_BYTES && width * height <= PORTRAIT_INPUT_PIXELS) return file;

  const canvas = document.createElement('canvas');
  // Match the centered preview and leave room for the final server resize.
  const size = Math.min(width, height, PORTRAIT_SIZE * 2);
  const crop = Math.min(width, height);
  canvas.width = size;
  canvas.height = size;
  const context = canvas.getContext('2d');
  if (!context || !size) throw new Error('This photo could not be resized. Try a different image.');
  context.imageSmoothingQuality = 'high';
  try {
    context.drawImage(preview, (width - crop) / 2, (height - crop) / 2, crop, crop, 0, 0, size, size);
    // Browsers without WebP encoding fall back to PNG, which the server also accepts.
    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/webp', 0.92));
    if (blob?.size && blob.size <= PORTRAIT_INPUT_BYTES && PORTRAIT_IMAGE_TYPES.some(type => type === blob.type)) {
      return new File([blob], `portrait.${blob.type.split('/')[1]}`, { type: blob.type });
    }
  } finally {
    canvas.width = 0;
    canvas.height = 0;
  }
  throw new Error('This photo could not be resized. Try a different image.');
}
