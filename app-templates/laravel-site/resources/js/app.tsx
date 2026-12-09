import './bootstrap';
import { createInertiaApp } from '@inertiajs/react';
import NarrowLayout from '@/layouts/narrow-layout';
import RootLayout from '@/layouts/root-layout';
import SiteLayout from '@/layouts/site-layout';

const appName = import.meta.env.VITE_APP_NAME || 'Laravel';

createInertiaApp({
  title: (title) => (title ? `${title} - ${appName}` : appName),
  layout: (name) => {
    switch (true) {
      case name.startsWith('auth/'):
      case name.startsWith('settings/'):
        return [RootLayout, SiteLayout, NarrowLayout];
      default:
        return [RootLayout, SiteLayout];
    }
  },
  strictMode: true,
  withApp(app, { page }) {
    const ziggy = page.props.ziggy as
      | ({ location: string } & Record<string, unknown>)
      | undefined;

    if (ziggy) {
      (globalThis as typeof globalThis & { Ziggy?: unknown }).Ziggy = {
        ...ziggy,
        location: new URL(ziggy.location),
      };
    }

    return app;
  },
  progress: {
    color: '#4B5563',
  },
});
