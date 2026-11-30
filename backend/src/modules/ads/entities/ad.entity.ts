import { Column, Entity } from 'typeorm';
import { BaseEntity } from '../../../common/entities/base.entity';

/**
 * A promotional banner (e.g. a medicine or brace offer) shown at the top of the
 * patient screens. Admin-managed; patients only ever see active ads inside their
 * optional start/end window.
 */
@Entity('ads')
export class Ad extends BaseEntity {
  @Column({ length: 120 })
  title: string;

  @Column({ type: 'text', nullable: true })
  body?: string | null;

  /** Storage key of the banner image (StorageService), if one was uploaded. */
  @Column({ name: 'image_key', type: 'varchar', nullable: true })
  imageKey?: string | null;

  @Column({ name: 'image_content_type', type: 'varchar', nullable: true })
  imageContentType?: string | null;

  /** Where tapping the banner goes (http/https only). */
  @Column({ name: 'link_url', type: 'varchar', nullable: true })
  linkUrl?: string | null;

  @Column({ name: 'is_active', default: true })
  isActive: boolean;

  /** Lower shows first. */
  @Column({ name: 'sort_order', type: 'int', default: 0 })
  sortOrder: number;

  @Column({ name: 'starts_at', type: 'timestamptz', nullable: true })
  startsAt?: Date | null;

  @Column({ name: 'ends_at', type: 'timestamptz', nullable: true })
  endsAt?: Date | null;
}
