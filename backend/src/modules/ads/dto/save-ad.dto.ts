import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsDateString,
  IsInt,
  IsOptional,
  IsString,
  IsUrl,
  MaxLength,
  MinLength,
} from 'class-validator';

// Ads are sent as multipart/form-data (so an image can ride along), where every
// field arrives as a string - these turn them back into real types. An empty
// string means "clear this field".
const toBool = ({ value }: { value: unknown }) =>
  value === true || value === 'true' ? true : value === false || value === 'false' ? false : value;
const toInt = ({ value }: { value: unknown }) =>
  typeof value === 'string' && value.trim() !== '' ? Number(value) : value;
const emptyToNull = ({ value }: { value: unknown }) =>
  typeof value === 'string' && value.trim() === '' ? null : value;

class AdFieldsDto {
  @IsOptional()
  @Transform(emptyToNull)
  @IsString()
  @MaxLength(500)
  body?: string | null;

  @IsOptional()
  @Transform(emptyToNull)
  @IsUrl({ protocols: ['http', 'https'], require_protocol: true }, { message: 'linkUrl must be an http(s) URL' })
  linkUrl?: string | null;

  @IsOptional()
  @Transform(toBool)
  @IsBoolean()
  isActive?: boolean;

  @IsOptional()
  @Transform(toInt)
  @IsInt()
  sortOrder?: number;

  @IsOptional()
  @Transform(emptyToNull)
  @IsDateString()
  startsAt?: string | null;

  @IsOptional()
  @Transform(emptyToNull)
  @IsDateString()
  endsAt?: string | null;
}

export class CreateAdDto extends AdFieldsDto {
  @IsString()
  @MinLength(1)
  @MaxLength(120)
  title: string;
}

export class UpdateAdDto extends AdFieldsDto {
  @IsOptional()
  @IsString()
  @MinLength(1)
  @MaxLength(120)
  title?: string;

  /** True removes the current image without uploading a new one. */
  @IsOptional()
  @Transform(toBool)
  @IsBoolean()
  removeImage?: boolean;
}
