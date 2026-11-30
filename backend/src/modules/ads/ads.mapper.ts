import { Ad } from './entities/ad.entity';

export interface AdView {
  id: string;
  title: string;
  body: string | null;
  linkUrl: string | null;
  /** Relative to the API base URL; carries a version so a replaced image is refetched. */
  imageUrl: string | null;
  isActive: boolean;
  sortOrder: number;
  startsAt: string | null;
  endsAt: string | null;
  createdAt: string;
  updatedAt: string;
}

export function toAdView(ad: Ad): AdView {
  return {
    id: ad.id,
    title: ad.title,
    body: ad.body ?? null,
    linkUrl: ad.linkUrl ?? null,
    imageUrl: ad.imageKey ? `/ads/${ad.id}/image?v=${ad.updatedAt.getTime()}` : null,
    isActive: ad.isActive,
    sortOrder: ad.sortOrder,
    startsAt: ad.startsAt ? ad.startsAt.toISOString() : null,
    endsAt: ad.endsAt ? ad.endsAt.toISOString() : null,
    createdAt: ad.createdAt.toISOString(),
    updatedAt: ad.updatedAt.toISOString(),
  };
}
