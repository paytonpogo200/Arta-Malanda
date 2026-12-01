import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  reactStrictMode: true,
  outputFileTracingIncludes: { '/api/assets/workbook': ['./src/features/exploration/loot-workbook-template.xlsx'] },
  ...(process.env.ARTA_CATALOG_BROWSER_TEST === '1' ? {
    distDir: '.next/catalog-browser',
    typescript: { tsconfigPath: '.next/catalog-browser-tsconfig.json' }
  } : {})
};

export default nextConfig;
