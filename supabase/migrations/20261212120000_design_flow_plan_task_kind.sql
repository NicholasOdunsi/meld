-- Waly plans a whole prototype flow before building it (Canvas prototype flows, Part 2).
-- Only the enum value lives here: a new value can't be used in the transaction that adds it,
-- and 20261212120100_design_flows.sql uses it.
alter type public.ai_task_kind add value if not exists 'design_flow_plan';
