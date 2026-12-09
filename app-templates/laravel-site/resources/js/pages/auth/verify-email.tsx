// Components
import { Form, Head } from '@inertiajs/react';
import Heading from '@/components/heading';
import TextLink from '@/components/text-link';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';

export default function VerifyEmail({ status }: { status?: string }) {
  return (
    <>
      <Head title="Email verification" />
      <Heading
        as="h1"
        title="Verify email"
        description="Please verify your email address by clicking on the link we just emailed to you."
      />

      {status === 'verification-link-sent' && (
        <div className="mb-4 text-center text-sm font-medium text-green-600">
          A new verification link has been sent to the email address you
          provided during registration.
        </div>
      )}

      <Form
        action={route('verification.send')}
        method="post"
        className="space-y-6 text-center"
      >
        {({ processing }) => (
          <>
            <Button disabled={processing} variant="secondary">
              {processing && <Spinner />}
              Resend verification email
            </Button>

            <TextLink
              href={route('logout')}
              method="post"
              className="mx-auto block text-sm"
            >
              Log out
            </TextLink>
          </>
        )}
      </Form>
    </>
  );
}
