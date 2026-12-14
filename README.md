# AWS export - account 509852961276, us-east-1

Exported 2026-12-14 10:23 -06:00 by arn:aws:sts::509852961276:assumed-role/AWSReservedSSO_ToastAdministrator_7560f5055032d00e/cory.menear using Export-AwsForDecommission.ps1.

| Item | Count |
|---|---|
| S3 buckets synced | 1 |

Notes:
- `connect/<instance>/contact-flows/*.content.json` is the flow JSON you can import into a new instance.
- `lex/<bot>/bot-export.zip` (ignored by Git; the unzipped `definition/` is committed) can be imported into Lex V2.
- Lambda environment variables, DynamoDB items, Connect users and secret names are only in `_local-only/` (not committed).
- 0 warning(s); see _export-warnings.log.