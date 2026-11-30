import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { Ad } from './entities/ad.entity';
import { AdsService } from './ads.service';
import { AdsController } from './ads.controller';
import { StorageModule } from '../storage/storage.module';

@Module({
  imports: [TypeOrmModule.forFeature([Ad]), StorageModule],
  providers: [AdsService],
  controllers: [AdsController],
})
export class AdsModule {}
