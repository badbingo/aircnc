import type { Language } from '../lib/i18n';
import type { Role } from './types';

export type Profile = {
  id: string;
  display_name: string;
  preferred_language: Language;
};

export type Membership = {
  membership_id: string;
  property_id: string;
  property_name: string;
  unit_id: string;
  unit_name: string;
  tenancy_id: string | null;
  role: Role | 'co_tenant';
  status: string;
  joined_at: string | null;
};

export function toAppRole(role: Membership['role']): Role {
  return role === 'landlord' ? 'landlord' : 'tenant';
}
