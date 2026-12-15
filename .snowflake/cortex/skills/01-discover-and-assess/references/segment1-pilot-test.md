---
name: segment1-pilot-test
description: This skill defines the end-to-end pilot scenario that proves Segment 1, Discover & Assess, works on the platform, including the demo source data, project setup through app procedures, running each agent, blanket demo approvals, expected results, and the non-ideal paths to exercise. Use this skill for any task involving generating or running the smoke test, preparing the internal demo, or checking a fresh deployment.
---

# Segment 1 Pilot Test

## Overview

This is the "one simple scenario end to end" for the internal demo. It uses a tiny fake CRM with deliberate problems, so every agent has something real to find.

## When to Use

- After a fresh deployment.
- Before the internal team session or a client demo.
- After changing any agent's instructions or tools.

## Instructions

1. As `FW_ADMIN`, create the demo source `FW_DEMO_SOURCE.CRM` and grant `FW_AGENT_SERVICE` read access:

    | Object | Content |
    | --- | --- |
    | `REGIONS` | 3 regions, with a comment |
    | `CUSTOMERS` | 5 rows, with a comment. Includes a duplicate CUSTOMER_ID 4, a NULL email, a malformed email, STATUS 'X' and REGION_ID 9 (no such region) |
    | `ORDERS` | 3 orders, no comment |
    | `V_CUSTOMER_REVENUE` | View joining the three tables |
    | `CUSTOMERS_BKP_2023` | Copy of CUSTOMERS, which should be flagged likely out of scope |

2. As `FW_LEAD_VALIDATOR`, do what the app would do:
    - `SP_CREATE_PROJECT('Demo Customer 360', 'Demo Client', ...)`, then capture the id with `RESULT_SCAN(LAST_QUERY_ID())`.
    - Add 2 objectives: revenue per customer and region (0.90), and protecting customer personal data (0.80).
    - Add 4 tickets:
        - a daily refresh by 7am IST, matching finance within 0.5%;
        - an hourly refresh, which contradicts the first ticket;
        - privacy rules: mask name and email, keep 7 years;
        - workshop notes: CRM is the source, there are duplicates, and "fast and user friendly", which is untestable.
    - Register `FW_DEMO_SOURCE` with schema filter `CRM` as SNOWFLAKE_NATIVE, with access approved.
    - Call `SP_START_PROJECT`.
3. Run each stage without waiting for the task: `CALL SP_DISPATCH()` as `FW_AGENT_SERVICE`. Then check `VW_AGENT_STAGE_STATUS`, `VW_REVIEW_QUEUE` and `TBL_AUDIT_LOG`.
4. Requirements stage:
    - Expect a CONTRADICTION finding (daily vs hourly), an AMBIGUOUS finding ("fast and user friendly"), and clarification questions.
    - Demo approval: a scripting block resolves blocking findings and approves every pending requirement. Then call `SP_RECORD_DECISION(..., 'APPROVE')`.
    - Expect baseline v1, with Discovery queued.
5. Discovery stage:
    - Expect SCOPE findings for every table and the view, with `CUSTOMERS_BKP_2023` marked LIKELY_OUT_OF_SCOPE, plus an UNDOCUMENTED finding for ORDERS.
    - Decide in bulk per finding type, then approve.
    - Optionally set a source config for CUSTOMERS: key CUSTOMER_ID, required columns, a row range, accepted STATUS values A and I, an email format rule, and a REGION_ID foreign key to REGIONS.
6. Data Assessment stage:
    - Expect CUSTOMERS to show key, format, accepted-value and referential failures, with HIGH risk from the name and email.
    - Decide RETURN_FOR_REMEDIATION for NOT_READY sources and DOWNGRADE for the rest, then approve.
    - Expect the project to be AWAITING_NEXT_SEGMENT, with rows in `V_APPROVED_SOURCES`.
7. Exercise the non-ideal paths:
    - MODIFY on any handoff: the agent reruns on the same thread and lists how each comment was handled.
    - `SP_SKIP_AGENT(project, 'DISCOVERY_AGENT', reason)`.
    - `SP_REOPEN_AGENT(project, 'REQUIREMENTS_AGENT', reason)`: downstream approvals become SUPERSEDED.
    - `SP_RETRY_AGENT` after a forced failure.

## Coding Conventions

- Keep demo approvals clearly labelled "Smoke test"; never reuse them for a real project.
- Run in a non-production account.
- Record what each agent produced for the internal presentation.
