-- Reserved for environments that applied an earlier development migration.
-- Authorization predicates now live in the non-exposed authz schema.
grant usage on schema authz to authenticated;
