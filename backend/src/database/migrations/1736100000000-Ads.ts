import { MigrationInterface, QueryRunner } from 'typeorm';

/** Admin-managed banner ads shown at the top of the patient screens. */
export class Ads1736100000000 implements MigrationInterface {
  name = 'Ads1736100000000';

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "ads" (
        "id" uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
        "created_at" timestamptz NOT NULL DEFAULT now(),
        "updated_at" timestamptz NOT NULL DEFAULT now(),
        "title" varchar(120) NOT NULL,
        "body" text,
        "image_key" varchar,
        "image_content_type" varchar,
        "link_url" varchar,
        "is_active" boolean NOT NULL DEFAULT true,
        "sort_order" integer NOT NULL DEFAULT 0,
        "starts_at" timestamptz,
        "ends_at" timestamptz
      )
    `);
    await queryRunner.query(
      `CREATE INDEX IF NOT EXISTS "idx_ads_active_order" ON "ads" ("is_active", "sort_order")`,
    );
  }

  public async down(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(`DROP TABLE IF EXISTS "ads"`);
  }
}
