import type { DeleteDependency, SafeDeleteResult } from '../../data/portfolio';
import type { PropertyCopyKey, PropertyTranslator } from './propertyCopy';

const DEPENDENCY_KEYS: Record<string, PropertyCopyKey> = {
  tenancies: 'property.delete.dependency.tenancies',
  leases: 'property.delete.dependency.lease',
  maintenance_requests: 'property.delete.dependency.maintenance_requests',
  rental_applications: 'property.delete.dependency.rental_applications',
  audit_events: 'property.delete.dependency.audit_events',
  marketplace_listings: 'property.delete.dependency.marketplace_listings',
  invitations: 'property.delete.dependency.invitations',
  messages: 'property.delete.dependency.messages',
  house_rules: 'property.delete.dependency.house_rules',
  maintenance_plans: 'property.delete.dependency.maintenance_plans',
  service_providers: 'property.delete.dependency.service_providers',
};

export function dependencyLabel(dependency: DeleteDependency, t: PropertyTranslator): string {
  const key = DEPENDENCY_KEYS[dependency.table];
  const label = key ? t(key) : t('property.delete.dependency.other');
  return `${label} (${dependency.count})`;
}

export function safeDeleteBlockMessage(result: SafeDeleteResult, t: PropertyTranslator): string {
  if (result.reason === 'last_unit') return t('property.delete.blockedLastUnit');
  if (result.reason === 'dependencies') {
    if (!result.dependencies.length) return t('property.delete.blockedGeneric');
    return t('property.delete.blockedHistory', {
      items: result.dependencies.map(dependency => dependencyLabel(dependency, t)).join('、'),
    });
  }
  return t('property.delete.blockedUnknown');
}
