import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { v4 as uuid } from 'uuid';
import { Ad } from './entities/ad.entity';
import { CreateAdDto, UpdateAdDto } from './dto/save-ad.dto';
import { StorageService } from '../storage/storage.service';
import { AdView, toAdView } from './ads.mapper';

export const AD_IMAGE_TYPES: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};
export const AD_IMAGE_MAX_BYTES = 2 * 1024 * 1024;

export interface UploadedImage {
  buffer: Buffer;
  mimetype: string;
  size: number;
}

@Injectable()
export class AdsService {
  constructor(
    @InjectRepository(Ad) private readonly repo: Repository<Ad>,
    private readonly storage: StorageService,
  ) {}

  /** What patients see: active ads inside their date window, in display order. */
  async listActive(now = new Date()): Promise<AdView[]> {
    const ads = await this.repo.find({
      where: { isActive: true },
      order: { sortOrder: 'ASC', createdAt: 'DESC' },
    });
    return ads
      .filter((a) => (!a.startsAt || a.startsAt <= now) && (!a.endsAt || a.endsAt > now))
      .map(toAdView);
  }

  async listAll(): Promise<AdView[]> {
    const ads = await this.repo.find({ order: { sortOrder: 'ASC', createdAt: 'DESC' } });
    return ads.map(toAdView);
  }

  async create(dto: CreateAdDto, image?: UploadedImage): Promise<AdView> {
    const ad = this.repo.create({
      title: dto.title.trim(),
      body: dto.body?.trim() || null,
      linkUrl: dto.linkUrl || null,
      isActive: dto.isActive ?? true,
      sortOrder: dto.sortOrder ?? 0,
      startsAt: dto.startsAt ? new Date(dto.startsAt) : null,
      endsAt: dto.endsAt ? new Date(dto.endsAt) : null,
    });
    this.assertWindow(ad);
    if (image) await this.attachImage(ad, image);
    return toAdView(await this.repo.save(ad));
  }

  async update(id: string, dto: UpdateAdDto, image?: UploadedImage): Promise<AdView> {
    const ad = await this.findOrThrow(id);
    if (dto.title !== undefined) ad.title = dto.title.trim();
    if (dto.body !== undefined) ad.body = dto.body?.trim() || null;
    if (dto.linkUrl !== undefined) ad.linkUrl = dto.linkUrl || null;
    if (dto.isActive !== undefined) ad.isActive = dto.isActive;
    if (dto.sortOrder !== undefined) ad.sortOrder = dto.sortOrder;
    if (dto.startsAt !== undefined) ad.startsAt = dto.startsAt ? new Date(dto.startsAt) : null;
    if (dto.endsAt !== undefined) ad.endsAt = dto.endsAt ? new Date(dto.endsAt) : null;
    this.assertWindow(ad);

    let staleImageKey: string | null | undefined;
    if (image) {
      staleImageKey = ad.imageKey;
      await this.attachImage(ad, image);
    } else if (dto.removeImage && ad.imageKey) {
      staleImageKey = ad.imageKey;
      ad.imageKey = null;
      ad.imageContentType = null;
    }
    const saved = await this.repo.save(ad);
    // Only once the row points away from it, so a failed save never leaves the
    // ad referencing a deleted file.
    if (staleImageKey) await this.storage.delete(staleImageKey);
    return toAdView(saved);
  }

  async remove(id: string) {
    const ad = await this.findOrThrow(id);
    await this.repo.remove(ad);
    if (ad.imageKey) await this.storage.delete(ad.imageKey);
    return { id, deleted: true };
  }

  async image(id: string): Promise<{ buffer: Buffer; contentType: string }> {
    const ad = await this.findOrThrow(id);
    if (!ad.imageKey) throw new NotFoundException('This ad has no image');
    return {
      buffer: await this.storage.read(ad.imageKey),
      contentType: ad.imageContentType || 'application/octet-stream',
    };
  }

  private async findOrThrow(id: string) {
    const ad = await this.repo.findOne({ where: { id } });
    if (!ad) throw new NotFoundException('Ad not found');
    return ad;
  }

  private assertWindow(ad: Ad) {
    if (ad.startsAt && ad.endsAt && ad.endsAt <= ad.startsAt) {
      throw new BadRequestException('endsAt must be after startsAt');
    }
  }

  private async attachImage(ad: Ad, image: UploadedImage) {
    const ext = AD_IMAGE_TYPES[image.mimetype];
    if (!ext) throw new BadRequestException('Image must be a JPEG, PNG or WebP');
    if (image.size > AD_IMAGE_MAX_BYTES) throw new BadRequestException('Image must be 2 MB or smaller');
    const key = `ads/${uuid()}.${ext}`;
    await this.storage.save(key, image.buffer, image.mimetype);
    ad.imageKey = key;
    ad.imageContentType = image.mimetype;
  }
}
