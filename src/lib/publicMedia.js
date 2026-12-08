import { supabase } from '../supabase';
import { validatePhoto } from './listings';

// Storefront logos, covers and stay photos live in the existing public
// listing-images bucket. Paths start with the signed-in owner's id, which is
// exactly what the bucket policy requires, so a public page can display the
// image without a signed URL.
export async function uploadPublicImage(user, file, folder = 'media') {
  if (!file) return null;
  if (!user?.id) throw new Error('Sign in again before uploading an image.');
  const extension = await validatePhoto(file);
  const { data, error } = await supabase.auth.getUser();
  if (error || data.user?.id !== user.id) {
    throw new Error('Your session changed. Sign in again before uploading.');
  }
  const safeFolder = String(folder || 'media').toLowerCase().replace(/[^a-z0-9-]/g, '').slice(0, 24) || 'media';
  const path = `${user.id}/${safeFolder}/${crypto.randomUUID()}.${extension}`;
  const uploaded = await supabase.storage
    .from('listing-images')
    .upload(path, file, { upsert: false, contentType: file.type });
  if (uploaded.error) {
    throw new Error('The image could not be uploaded. Check your connection and try again.');
  }
  return supabase.storage.from('listing-images').getPublicUrl(path).data.publicUrl;
}
