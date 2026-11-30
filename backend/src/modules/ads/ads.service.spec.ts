import { BadRequestException } from '@nestjs/common';
import { AdsService } from './ads.service';

function fakeRepo(initial: any[] = []) {
  const rows: any[] = [...initial];
  let n = 1;
  return {
    rows,
    create: jest.fn((d: any) => ({ ...d })),
    save: jest.fn(async (e: any) => {
      if (!e.id) {
        e.id = `00000000-0000-4000-8000-00000000000${n++}`;
        e.createdAt = new Date();
      }
      e.updatedAt = new Date();
      const i = rows.findIndex((r) => r.id === e.id);
      if (i >= 0) rows[i] = e;
      else rows.push(e);
      return e;
    }),
    find: jest.fn(async ({ where }: any = {}) =>
      rows
        .filter((r) => !where || Object.entries(where).every(([k, v]) => r[k] === v))
        .sort((a, b) => a.sortOrder - b.sortOrder),
    ),
    findOne: jest.fn(async ({ where }: any) => rows.find((r) => r.id === where.id) || null),
    remove: jest.fn(async (e: any) => rows.splice(rows.indexOf(e), 1)),
  };
}

function fakeStorage() {
  const files = new Map<string, Buffer>();
  return {
    files,
    save: jest.fn(async (key: string, buf: Buffer) => {
      files.set(key, buf);
      return { storageKey: key, storageBackend: 'local' };
    }),
    read: jest.fn(async (key: string) => files.get(key)!),
    delete: jest.fn(async (key: string) => void files.delete(key)),
  };
}

const png = { buffer: Buffer.from('png'), mimetype: 'image/png', size: 3 };
const t = (iso: string) => new Date(iso);

describe('AdsService', () => {
  it('patients only see active ads inside their date window, in sort order', async () => {
    const base = { createdAt: t('2026-01-01'), updatedAt: t('2026-01-01') };
    const repo = fakeRepo([
      { id: 'b', title: 'Second', isActive: true, sortOrder: 2, ...base },
      { id: 'a', title: 'First', isActive: true, sortOrder: 1, ...base },
      { id: 'off', title: 'Paused', isActive: false, sortOrder: 0, ...base },
      { id: 'future', title: 'Future', isActive: true, sortOrder: 0, startsAt: t('2026-12-01'), ...base },
      { id: 'over', title: 'Expired', isActive: true, sortOrder: 0, endsAt: t('2026-11-01'), ...base },
    ]);
    const service = new AdsService(repo as any, fakeStorage() as any);

    const ads = await service.listActive(t('2026-11-30'));

    expect(ads.map((a) => a.title)).toEqual(['First', 'Second']);
  });

  it('stores an uploaded image and exposes a versioned image URL', async () => {
    const storage = fakeStorage();
    const service = new AdsService(fakeRepo() as any, storage as any);

    const ad = await service.create({ title: 'Calcium + D3, 20% off' }, png);

    expect(storage.files.size).toBe(1);
    expect(ad.imageUrl).toMatch(new RegExp(`^/ads/${ad.id}/image\\?v=\\d+$`));
    expect(ad.isActive).toBe(true);
  });

  it('rejects a non-image upload', async () => {
    const service = new AdsService(fakeRepo() as any, fakeStorage() as any);
    await expect(
      service.create({ title: 'x' }, { buffer: Buffer.from(''), mimetype: 'application/pdf', size: 1 }),
    ).rejects.toBeInstanceOf(BadRequestException);
  });

  it('rejects an end date before the start date', async () => {
    const service = new AdsService(fakeRepo() as any, fakeStorage() as any);
    await expect(
      service.create({ title: 'x', startsAt: '2026-12-10T00:00:00Z', endsAt: '2026-12-01T00:00:00Z' }),
    ).rejects.toBeInstanceOf(BadRequestException);
  });

  it('replacing the image deletes the old file; deleting the ad deletes its image', async () => {
    const storage = fakeStorage();
    const service = new AdsService(fakeRepo() as any, storage as any);
    const ad = await service.create({ title: 'Brace offer' }, png);
    const firstKey = [...storage.files.keys()][0];

    await service.update(ad.id, { isActive: false }, { ...png, mimetype: 'image/jpeg' });
    expect(storage.files.has(firstKey)).toBe(false);
    expect(storage.files.size).toBe(1);

    await service.remove(ad.id);
    expect(storage.files.size).toBe(0);
  });
});
