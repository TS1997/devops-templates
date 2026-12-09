export type SharedPageProps = {
  name: string;
  user?: User;
  locale: string;
  defaultLocale: string;
  supportedLocales: string[];
};
export type User = {
  name: string;
  email: string;
  emailVerifiedAt?: string;
};
