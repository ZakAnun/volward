import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { DOWNLOADS, GITHUB_RELEASES_URL, PAGE_COPY } from '../src/lib/site';

describe('site data', () => {
  it('supplies all-releases fallback download data', () => {
    expect(DOWNLOADS.en.map((item) => item.fileName)).toEqual([
      'volward-latest-macos-arm64.zip',
      'volward-latest-macos-x64.zip',
      'VolwardSetup-latest-windows-x64.exe',
      'Volward-latest-linux-x86_64.AppImage',
    ]);
    expect(DOWNLOADS.en.map((item) => item.href)).toEqual(Array(4).fill(GITHUB_RELEASES_URL));
  });

  it('keeps the EN and ZH copy keys aligned', () => {
    expect(Object.keys(PAGE_COPY.en)).toEqual(Object.keys(PAGE_COPY.zh));
  });

  it('supplies a localized Chinese platform accessible name', () => {
    expect(PAGE_COPY.zh.downloadPlatformAriaLabel).toBe('适用于 {platform} 的 Volward');
  });
});

const WORKFLOW_STEP_IDS = ['scan', 'browse', 'filter', 'ai', 'clean'] as const;

describe('product tour copy', () => {
  it('defines five workflow steps in order for EN and ZH', () => {
    for (const locale of ['en', 'zh'] as const) {
      const steps = PAGE_COPY[locale].productTour.steps;
      expect(steps.map((s) => s.id)).toEqual(WORKFLOW_STEP_IDS);
    }
  });

  it('keeps productTour keys aligned between locales', () => {
    expect(Object.keys(PAGE_COPY.en.productTour)).toEqual(Object.keys(PAGE_COPY.zh.productTour));
  });

  it.each(['en', 'zh'] as const)('ships a 16:9 AI preview for %s', (locale) => {
    const { aiPreviewImage } = PAGE_COPY[locale].productTour.mockupLabels;
    expect(aiPreviewImage).toBe(`/previews/ai-analysis-${locale}.png`);

    const image = readFileSync(new URL(`../public${aiPreviewImage}`, import.meta.url));
    expect(image.toString('ascii', 12, 16)).toBe('IHDR');
    const width = image.readUInt32BE(16);
    const height = image.readUInt32BE(20);
    expect(width / height).toBeCloseTo(16 / 9);
  });

  it('includes mockupLabels required by filter and clean states', () => {
    for (const locale of ['en', 'zh'] as const) {
      const labels = PAGE_COPY[locale].productTour.mockupLabels;
      expect(labels.filterAll).toBeTruthy();
      expect(labels.stickyBrowseResults).toBeTruthy();
      expect(labels.scanActionRescan).toBeTruthy();
      expect(labels.moveToTrash).toBeTruthy();
      expect(labels.scanning).toBeTruthy();
      expect(labels.navSubtitle).toBeTruthy();
      expect(labels.resultsSummary).toBeTruthy();
      expect(labels.stickySelected).toBeTruthy();
      expect(labels.trashActionEmpty).toBeTruthy();
    }
  });

  it('includes shortName and hook for each workflow step', () => {
    for (const locale of ['en', 'zh'] as const) {
      for (const step of PAGE_COPY[locale].productTour.steps) {
        expect(step.shortName).toBeTruthy();
        expect(step.title || step.hook).toBeTruthy();
        if (step.hook) {
          expect(step.hook.length).toBeLessThan(step.id === 'ai' ? 120 : 80);
        }
        if (step.title) {
          expect(step.title.length).toBeLessThan(80);
        }
      }
    }
  });
});
