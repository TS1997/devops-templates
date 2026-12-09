import type { PropsWithChildren } from 'react';

export default function NarrowLayout({ children }: PropsWithChildren) {
  return <div className="mx-auto w-full max-w-xl px-4 py-12">{children}</div>;
}
