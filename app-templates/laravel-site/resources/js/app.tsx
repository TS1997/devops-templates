import './bootstrap';
import { createInertiaApp } from '@inertiajs/react';
import { initErrorTracking } from '@ts1997/error-tracking';
import { Toaster } from '@/components/ui/sonner';
import { TooltipProvider } from '@/components/ui/tooltip';
import { initializeTheme } from '@/hooks/use-appearance';
import AppLayout from '@/layouts/app-layout';
import AuthLayout from '@/layouts/auth-layout';
import SettingsLayout from '@/layouts/settings/layout';

const appName = import.meta.env.VITE_APP_NAME || 'Laravel';

initErrorTracking();

createInertiaApp({
  title: (title) => (title ? `${title} - ${appName}` : appName),
  layout: (name) => {
    switch (true) {
      case name === 'welcome':
        return null;
      case name.startsWith('auth/'):
        return AuthLayout;
      case name.startsWith('settings/'):
        return [AppLayout, SettingsLayout];
      default:
        return AppLayout;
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

    return (
      <TooltipProvider delayDuration={0}>
        {app}
        <Toaster />
      </TooltipProvider>
    );
  },
  progress: {
    color: '#4B5563',
  },
});

// This will set light / dark mode on load...
initializeTheme();
