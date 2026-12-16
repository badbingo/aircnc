import { PHOTO_MAX_BYTES, documentKind } from '../../data/propertyV2';

export type PreparedUnitPhoto = {
  blob: Blob;
  extension: 'jpg' | 'png' | 'webp';
  width: number;
  height: number;
};

export type PhotoFileErrorCode = 'size' | 'type' | 'dimensions';

export async function prepareUnitPhoto(file: File): Promise<PreparedUnitPhoto> {
  if (file.size <= 0 || file.size > PHOTO_MAX_BYTES) throw new Error('photo_size_invalid');
  const header = new Uint8Array(await file.slice(0, 16).arrayBuffer());
  const kind = documentKind(header, file.type, file.name);
  if (!kind || (kind.mime !== 'image/jpeg' && kind.mime !== 'image/png' && kind.mime !== 'image/webp')) {
    throw new Error('photo_type_invalid');
  }
  if (typeof createImageBitmap !== 'function') throw new Error('photo_decode_unsupported');
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    throw new Error('photo_type_invalid');
  }
  const { width, height } = bitmap;
  bitmap.close?.();
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 || width > 20_000 || height > 20_000) {
    throw new Error('photo_dimensions_invalid');
  }
  const extension = kind.extension === 'jpg' || kind.extension === 'png' || kind.extension === 'webp'
    ? kind.extension
    : null;
  if (!extension) throw new Error('photo_type_invalid');
  return { blob: file, extension, width, height };
}
