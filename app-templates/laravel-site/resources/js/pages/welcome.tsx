import { Head, usePage } from '@inertiajs/react';
import Heading from '@/components/heading';
import type { SharedPageProps } from '@/generated/types/App/Data';

export default function Welcome() {
  const { name } = usePage<SharedPageProps>().props;

  return (
    <>
      <Head title="Welcome" />
      <div className="mx-auto w-full max-w-6xl px-4 py-12">
        <Heading
          as="h1"
          title={name}
          description="Replace this page with the site's start page."
        />
      </div>
    </>
  );
}
