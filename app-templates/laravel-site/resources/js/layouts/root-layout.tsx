import type { PropsWithChildren } from 'react';
import { Toaster } from '@/components/ui/sonner';

export default function RootLayout({ children }: PropsWithChildren) {
  return (
    <>
      <a
        href="#main"
        className="sr-only rounded-md bg-background px-4 py-2 font-medium shadow focus:not-sr-only focus:fixed focus:top-4 focus:left-4 focus:z-50"
      >
        Skip to content
      </a>
      {children}
      <Toaster />
    </>
  );
}
