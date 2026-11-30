import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
  Res,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { RolesGuard } from '../../common/guards/roles.guard';
import { Roles } from '../../common/decorators/roles.decorator';
import { Role } from '../../common/enums/role.enum';
import { AD_IMAGE_MAX_BYTES, AdsService, UploadedImage } from './ads.service';
import { CreateAdDto, UpdateAdDto } from './dto/save-ad.dto';

// multer stops reading past the limit, so an oversized upload never fills memory;
// the service re-checks size and type to give a clear error message.
const imageUpload = () => FileInterceptor('image', { limits: { fileSize: AD_IMAGE_MAX_BYTES } });

/**
 * Banner ads at the top of the patient screens.
 *
 * Patients are account-less, so the two read routes they use (`/ads/active` and
 * the image) are public; everything that changes ads is admin-only.
 */
@Controller('ads')
export class AdsController {
  constructor(private readonly ads: AdsService) {}

  /** PUBLIC - the ads the patient app shows right now. */
  @Get('active')
  active() {
    return this.ads.listActive();
  }

  /** PUBLIC - the banner image. */
  @Get(':id/image')
  async image(@Param('id', ParseUUIDPipe) id: string, @Res() res: any) {
    const { buffer, contentType } = await this.ads.image(id);
    // The URL carries ?v=<updatedAt>, so a replaced image gets a new URL and a
    // long cache lifetime is safe.
    res.set({ 'Content-Type': contentType, 'Cache-Control': 'public, max-age=86400' });
    res.send(buffer);
  }

  @UseGuards(JwtAuthGuard, RolesGuard)
  @Roles(Role.ADMIN)
  @Get()
  findAll() {
    return this.ads.listAll();
  }

  @UseGuards(JwtAuthGuard, RolesGuard)
  @Roles(Role.ADMIN)
  @Post()
  @UseInterceptors(imageUpload())
  create(@Body() dto: CreateAdDto, @UploadedFile() image?: UploadedImage) {
    return this.ads.create(dto, image);
  }

  @UseGuards(JwtAuthGuard, RolesGuard)
  @Roles(Role.ADMIN)
  @Put(':id')
  @UseInterceptors(imageUpload())
  update(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateAdDto,
    @UploadedFile() image?: UploadedImage,
  ) {
    return this.ads.update(id, dto, image);
  }

  @UseGuards(JwtAuthGuard, RolesGuard)
  @Roles(Role.ADMIN)
  @Delete(':id')
  remove(@Param('id', ParseUUIDPipe) id: string) {
    return this.ads.remove(id);
  }
}
