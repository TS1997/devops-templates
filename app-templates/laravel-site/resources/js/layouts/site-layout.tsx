import { Link, usePage } from '@inertiajs/react';
import type { PropsWithChildren } from 'react';
import type { SharedPageProps } from '@/generated/types/App/Data';

function isCurrent(href: string, url: string) {
  return new URL(href, 'http://localhost').pathname === url.split(/[?#]/)[0];
}

export default function SiteLayout({ children }: PropsWithChildren) {
  const { props, url } = usePage<SharedPageProps>();
  const { name, user } = props;
  const navItems = [{ title: 'Home', href: route('home') }];

  return (
    <div className="flex min-h-svh flex-col">
      <header className="border-b">
        <div className="mx-auto flex w-full max-w-6xl flex-wrap items-center gap-x-6 gap-y-2 px-4 py-4">
          <Link href={route('home')} className="font-semibold">
            {name}
          </Link>

          <nav aria-label="Main" className="ms-auto">
            <ul className="flex items-center gap-4">
              {navItems.map((item) => (
                <li key={item.href}>
                  <Link
                    href={item.href}
                    aria-current={
                      isCurrent(item.href, url) ? 'page' : undefined
                    }
                    className="hover:underline aria-[current=page]:font-medium"
                  >
                    {item.title}
                  </Link>
                </li>
              ))}
            </ul>
          </nav>

          <nav aria-label="Account">
            <ul className="flex items-center gap-4">
              {user ? (
                <>
                  <li>
                    <Link
                      href={route('profile.edit')}
                      className="hover:underline"
                    >
                      Profile
                    </Link>
                  </li>
                  <li>
                    <Link
                      href={route('security.edit')}
                      className="hover:underline"
                    >
                      Security
                    </Link>
                  </li>
                  <li>
                    <Link
                      href={route('logout')}
                      method="post"
                      as="button"
                      className="cursor-pointer hover:underline"
                    >
                      Log out
                    </Link>
                  </li>
                </>
              ) : (
                <li>
                  <Link href={route('login')} className="hover:underline">
                    Log in
                  </Link>
                </li>
              )}
            </ul>
          </nav>
        </div>
      </header>

      <main id="main" tabIndex={-1} className="flex-1 outline-none">
        {children}
      </main>

      <footer className="border-t">
        <div className="mx-auto w-full max-w-6xl px-4 py-6 text-sm text-muted-foreground">
          © {new Date().getFullYear()} {name}
        </div>
      </footer>
    </div>
  );
}
