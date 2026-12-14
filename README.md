# yp-integration

MuleSoft app that connects YourPolicy's Salesforce to Applied Epic. Built for Mission Control stories **PAN:10404** (feature PAN:10335, "One named connection Salesforce ↔ MuleSoft ↔ Applied Epic") and **PAN:29619** (list, preview and download Applied Epic files).

Source: https://github.com/HipTenRepo/YP-Mulesoft (private). Keep this README current when you change something.

## Status (2026-11-25)

| Piece | State |
|---|---|
| Mule → Salesforce (JWT bearer) | Works for YPHTDEV1 (local) and YPUAT (the Sandbox app) |
| Salesforce → Mule (Named Credential + Client ID Enforcement) | Credentials and policy in place, verified with curl. Salesforce-side callers (files component) being built |
| HTTPS listener | Self-signed cert per env, TLS 1.2/1.3 only |
| Applied Epic leg | OAuth client credentials against the Applied Epic sandbox (S2). Used by `/connection-test` and the files endpoints |
| Files (PAN:29619) | List, folder paging, counts, search, preview and download, on the dev and uat apps against S2. See "Applied Epic files" |
| Production | Not set up (config has TODO placeholders) |

## Architecture

One Mule app. No API-led layers (no separate system/process/experience apps). Layering lives inside the app:

- **Controller**: the APIkit flows generated from the RAML (`yp-integration-api.xml`).
- **Service**: business logic, as **sub-flows**.
- **Repository**: connector calls (Salesforce, later Applied Epic), as **sub-flows**.

Service and repository must be sub-flows so the global error handler runs once, at the controller.

```
Salesforce ──HTTPS, client_id/client_secret headers──▶ API Manager policy ──▶ yp-integration (CloudHub 2.0)
 (Named Credential YP_MuleSoft)                       (Client ID Enforcement)        │
                                                                                      ├──JWT bearer──▶ Salesforce REST API (as the integration user)
                                                                                      └──OAuth client credentials──▶ Applied Epic
Browser (preview frame / new tab) ──/download/{token}, no client credentials──────────────▶ yp-integration ──▶ Applied Epic file storage
```

**API spec**: RAML in Design Center, published to Exchange as `yp-integration-api` (current 1.1.3; group = Anypoint org id `fd64dbb6-4a14-442f-a8f2-0dfba976974e`). The app pulls it from Exchange. Change the spec in Design Center, publish a new version, bump it in `pom.xml` and re-scaffold; never hand-edit it under `src/main/resources/api`.

**Endpoints** (base `/api`):

| Endpoint | What it does |
|---|---|
| `GET /health` | `{status: "UP", application, environment, timestamp}` |
| `POST /connection-test` | Reads the integration user's own User record in Salesforce via JWT and reads one client from Applied Epic. Reports `CONNECTED` or `FAILED` for each leg |
| `POST /files/list` | One page of the folders and files of an Applied Epic client, opportunity or policy. With `view` set: one folder level, folder counts, one page of a folder's files, or a file search (see "Applied Epic files") |
| `POST /files/link` | A short-lived link to preview or download one file, checked against the record. Writes the audit row |
| `GET /download/{token}` | Public. Streams the file to the browser. The token is its only lock |
| `/console` | APIkit console |

**Errors**: `error-handling.xml` (`global-error-handler`) plus the mapping in `src/main/resources/modules/errors.dwl`. APIKIT errors → 400/404/405/406/415/501, everything else → 500 `INTERNAL_ERROR`. The response body follows the spec's `Error` type and carries an `x-correlation-id` header. Full detail goes only to the log.

## Files

| File | Purpose |
|---|---|
| `src/main/mule/global.xml` | Properties, secure properties, TLS context, HTTPS listener, Salesforce JWT config, API autodiscovery |
| `src/main/mule/yp-integration-api.xml` | APIkit router + endpoint flows |
| `src/main/mule/epic-files.xml`, `modules/epicFiles.dwl` | Files service: list, link, audit and error rows, download |
| `src/main/mule/applied-client.xml` | Applied Epic repository: token (cached), request with one retry on 401 |
| `src/main/mule/epic-files-upload.xml` | Uploads to Applied Epic: accept, send, sweep (retries included), log rows |
| `src/main/mule/salesforce-client.xml` | Salesforce repository: query, create, update, upsert, delete through the JWT connection; a file's data as a stream through REST |
| `src/main/java/yp/integration/SalesforceJwt.java` | Signs the JWT bearer assertion for the REST call, with the connector's key |
| `src/main/mule/error-handling.xml`, `modules/errors.dwl` | Global error handler |
| `src/main/resources/config/{env}.yaml` | Plain settings per environment |
| `src/main/resources/config/{env}-secure.yaml` | Secrets only, encrypted |
| `src/main/resources/keystores/` | Private keys. **Ignored by `.gitignore`, never commit.** Originals in `~/.yp-secrets/mulesoft/<env>/` |
| `mule-artifact.json` | Mule 4.12+, Java 17, `mule.key` marked as a secure property |

## Environments

Anypoint has two environments, Sandbox and Production. **Sandbox runs one app per org**: `yp-mulesoft-dev` for YPHTDEV1 and `yp-mulesoft-uat` for YPUAT. Each org's Named Credential `YP_MuleSoft` (and CSP trusted site) points at its own app; the repo holds the UAT URL, YPHTDEV1's is set in that org only. Uploads need this, because an app reads files back from the one org it logs in to. Both apps share API Manager instance 21216714, so the same client app credentials work for both. local, dev and uat all use the same Applied Epic sandbox credentials, for the S2 database (since 2026-12-11). The S1 app (`applied.previousS1`, used 2026-12-10 to 2026-12-11 for the large-volume tests, about 970,000 files) and the one with test client TEST - HipTen Dev (`applied.previousS1B`) are kept in the secure files but no longer used. To switch, swap the encrypted `clientId`/`clientSecret` pair with the kept one (same `mule.key`) and redeploy; the Applied token is cached in memory only, so a restart drops the old one. `yp-mulesoft-dev` has the persistent Object Store (Object Store v2) on; `yp-mulesoft-uat` has it off (checked 2026-12-14), so there upload locks, retries and sent markers are lost when the replica restarts.

| `mule.env` | Anypoint env | CloudHub app | Salesforce org | Integration username |
|---|---|---|---|---|
| `local` | (your machine) | none | YPHTDEV1 | `yourpolicy_mulesoft_integration@hipten.com.htdev1` |
| `dev` | Sandbox | `yp-mulesoft-dev` (https://yp-mulesoft-dev-pp2cnf.5sc6y6-2.usa-e2.cloudhub.io, runtime 4.13) | YPHTDEV1 | same as local |
| `uat` | Sandbox | `yp-mulesoft-uat` (https://yp-mulesoft-uat-pp2cnf.5sc6y6-3.usa-e2.cloudhub.io, runtime 4.12) | YPUAT | `yourpolicy_mulesoft_integration@hipten.com.uat` |
| `prod` | Production | TODO | YPProd | TODO |

**How config works**: `mule.env` (default `local`) picks `config/${mule.env}.yaml` and `config/${mule.env}-secure.yaml`. Secure values are AES / CBC / random IV, with **one `mule.key` per environment**. `mule.key` is never in the project: locally it's an environment variable, on CloudHub a protected property. Encrypt a new value with:

```
java -cp ~/AnypointStudio/tools/secure-properties-tool.jar com.mulesoft.tools.SecurePropertiesTool \
  string encrypt AES CBC "<that env's mule.key>" "<value>" --use-random-iv
```

## Authentication

### Mule → Salesforce: OAuth 2.0 JWT bearer

- **External Client App** `YP_MuleSoft_Integration` in each org. Scopes `Api` + `RefreshToken`: JWT never issues a refresh token, but Salesforce refuses the flow without that scope. It is pre-authorized for permission set `YP_MuleSoft_Integration_User` (AdminApprovedPreAuthorized). All other OAuth flows are off.
- **Certificate**: each org has its own key pair, generated locally with `keytool`. The public cert goes into `ExtlClntAppGlobalOauthSettings.certificate` at deploy time, so there's no UI upload. The Salesforce repo copy carries no cert or consumer key. The private key lives in `keystores/yp_private_{env}.jks` (alias `yp_mulesoft_integration`); its password is in `{env}-secure.yaml`.
- **Consumer key**: plain in `{env}.yaml` (a public identifier, not a secret). Read it back by retrieving `ExtlClntAppGlobalOauthSettings` into a scratch folder, never into git.
- **Integration user** "MuleSoft Integration User":
  - Salesforce Integration license; profile Minimum Access - API Only Integrations.
  - Permission Set Group `YP_MuleSoft_Integration` = `YP_MuleSoft_Integration_User` (empty) + `YP_Bypass_Automation`.
  - No object access yet. It comes with the field mapping, and needs the *Salesforce API Integration* permission set license first.
- **Test from the terminal**: `~/.yp-secrets/mulesoft/jwt-test.sh <keystore> <alias> <consumerKey> <username> <audience>`.
- **Errors that mislead**:
  - `user hasn't approved this consumer` means the username in the JWT matches no user.
  - `refresh_token scope is required` means the `RefreshToken` scope is missing.

### Salesforce → Mule

- **Salesforce side**: Named Credential `YP_MuleSoft` (URL: the Sandbox app + `/api` in both sandboxes) and External Credential `YP_MuleSoft`. The External Credential is Custom type, principal `YP_MuleSoft_Principal`, and sends headers `client_id` / `client_secret`. Those values were entered in the Salesforce UI.
- **Mule side**: API Manager instance **21216714** (Sandbox; prod gets its own) enforces Client ID Enforcement on those headers, on every path except `/download/*` (the policy's resource rule is `^(?!(/api)?/download/).*`). The browser opens `/download` links without credentials, so without that exclusion every preview and download answers 401. Exchange client app: "Salesforce UAT". The app registers through autodiscovery (`api.id` in each env yaml).
- **CloudHub 2.0 doesn't inject platform credentials.** The deployment needs `anypoint.platform.client_id` / `anypoint.platform.client_secret` (the Sandbox environment's credentials) as properties, or every call is blocked. Local runs disable the gatekeeper instead.

### HTTPS

- Self-signed PKCS12 per env: `keystores/yp-https-{env}.p12`, alias `yp-https`, valid 730 days, TLS 1.2/1.3 only.
- On CloudHub, **Last-Mile Security must be on**, otherwise you get 502s.
- **IP restriction (AC3) is open.** CloudHub 2.0 shared space has no static egress IPs, so the External Client App's IP policy is currently "Bypass".

## Applied Epic files

Stories PAN:29554 (feature), 29615 (Apex), 29617 (component), 29619 (this API).

- **List**: one Applied Epic page per call (`files.pageSize`, 50). `nextPageToken` is Applied's offset of the next page, blank on the last. Folders come on page 1 (Applied's folder list is agency-wide). Inactive files are left out. Each file has `available` (Applied status OK), `tooLarge`, `canPreview` (available, PDF or image, not too large) `largeFile` (over `files.largeFileBytes`; the page shows that it may take longer to open) and `linkedTo` (what the file is attached to in Applied, from its `attachedTos`: "Policy FSF16738141 001 - Prop", several joined with ", ", or "Activity" / "Client" when that is all; a description that already starts with the type, like Applied's "Opportunity - Renewal", loses that start so the type shows once) and `importantPolicyDocument`. A record Applied doesn't know answers `NOT_FOUND`.
- **Link**: `fileId` must be an Applied attachment id (a UUID, nothing else), because it goes into the Applied path (`REFUSED` otherwise). Reads the file from Applied and checks it is on the given record (`REFUSED` otherwise). `NOT_AVAILABLE` when the file is inactive, not OK, or Applied sends no download URL. Preview only for `files.previewTypes`. The link is `https://<host Salesforce called>/api/download/<token>` (from `X-Forwarded-Host` on CloudHub, `Host` locally): 64 random hex characters, stored in the Object Store `Epic_Files_Link_Store` for `files.linkTtlMinutes`. A download link works once; a preview link can be reopened until it expires.
- **Download**: gets a fresh signed URL from Applied and streams the file without buffering. Content type from an allow list, `inline` for previews, `attachment` for downloads. Both can be framed only by `files.frameAncestors` (images previews also sandboxed): the Salesforce page downloads through a hidden frame so the user stays on the page. `nosniff`, `no-store`, `no-referrer`. Expired or used link: 404. Applied or storage failure: 502 and an Error row.
- **Browsing a page at a time** (`epic-files-browse.xml`): `POST /files/list` with `view` set. The old list (no `view`) still works.
  - `folders`: one folder level by `parentId` (blank = top level), `offset`/`limit` (default 20, at most 500), with `total`. With `nameContains`, folders at any level whose name contains the text, flat, each with its `path` ("Claims › Photos"). Paths come from the full folder list, cached in `Epic_Files_Folder_Store` for `files.folderCacheMinutes`.
  - `counts`: direct file count per folder in `folderIds` (at most 50) and, with `includeAll`, of the whole record. Reads every file on the record, 500 per Applied call (the first call gives the total, the other pages run `files.countConcurrency` at a time), and counts them per folder in memory: one call for a record with up to 500 files, instead of one per folder (Applied's opportunity filter takes about 2 s a call). Files without a folder count only in `allCount`. A record Applied doesn't know answers `NOT_FOUND`; a failed call answers `UNAVAILABLE`.
  - `files`: one page of the files directly in `folderId` (with `includeSubfolders` true: also those in its sub folders), or of every file when blank, with `total` and each file's `folderPath`.
  - **Important policy documents first** (`files` and `search`): files flagged `importantPolicyDocument` in Applied Epic come before the rest. Sorting one page doesn't work with paging, so the flow reads every flagged file in scope first (`importantPolicyDocument=true`, 500 per call; they are few), fills the page from them, and reads the rest with `importantPolicyDocument=false`, its offset moved back by the number of flagged files (`pageSplit` and `stitchPage` in `modules/epicFiles.dwl`). `total` is both totals (for an offset past the end, Applied answers total 0, so the other files' total is read again from offset 0). Search matches the flagged files first, then scans the others. Each file has `importantPolicyDocument` (true/false). Folder counts are unchanged. The flag can only be set in Epic, not through the API.
  - `search`: file name or description contains `searchText` (2 to 100 characters, any case), in `folderId` and its sub folders, or in every file when blank. Reads `files.searchPageSize` files per Applied call, `files.searchConcurrency` calls at a time, and returns up to `files.searchMaxMatches` matches. Stops after `files.searchMaxFiles` files or `files.searchMaxSeconds` and then says `stopped` = true. The log line has counts and timings only, never the search text.
  - Each answer has `resultCode` (`OK`, `NOT_FOUND`, `REFUSED`, `UNAVAILABLE`). No Log__c row: Salesforce logs its own failures.
- **Log__c rows**: one Info / Resolved row per link handed out (PREVIEWED or DOWNLOADED), one Error / New row per failed download. Never the file name, description or contents (files are treated as protected health information). Written in the background; a rejected row is logged as a WARN.

| `files.*` setting | Meaning |
|---|---|
| `frameAncestors` | Lightning domains allowed to frame a preview. The Sandbox app lists YPUAT and YPHTDEV1. Update after a sandbox refresh that changes a domain |
| `linkTtlMinutes` | Link lifetime (5) |
| `pageSize`, `folderPageSize` | Applied page sizes for files (50) and folders (100) |
| `previewMaxBytes` | Preview size limit; `0` = none (Your Policy's choice) |
| `largeFileBytes` | Files over this size get `largeFile` = true (50 MB) |
| `previewTypes` | Extensions that can be previewed: `pdf,png,jpg,jpeg,gif` |
| `storageTimeoutMs` | Timeout for the file storage request (60 s) |
| `folderCacheMinutes` | How long the full folder list is cached for paths (10) |
| `countConcurrency` | Count calls to Applied at the same time (5) |
| `searchPageSize`, `searchConcurrency` | Files per Applied call (500) and calls at the same time (4) during a search |
| `searchMaxFiles`, `searchMaxSeconds`, `searchMaxMatches` | Where a search stops: 10,000 files read, 25 s, 500 matches |

### Uploads (PAN:29620, not deployed yet)

A producer adds a file in Salesforce. The upload service (PAN:29616) marks the Content Version Sync to Epic with its Applied Epic target and folder, gives it to the integration user, and calls `POST /files/upload { contentVersionId }`. An id with anything before or after it (the spec's pattern lets a trailing line break through) answers 400. MuleSoft answers 202 at once and sends the file in the background (`epic-files-upload.xml`):

1. Lock the file (`Epic_Files_Upload_Lock_Store`), read its fields from Salesforce. The uploader is its `CreatedById`.
2. Check the Applied record and folder exist (404: held at once, `TARGET_NOT_FOUND` / `FOLDER_REFUSED`).
3. `POST /attachments` with `description`, `folder`, `receivedOn`, `attachTo` (`ACCOUNT`, `OPPORTUNITY` or `POLICY`) and `uploadFileName` (the title plus its extension; a name over Applied's 255 characters has its title part shortened and keeps the extension). The attachment id is kept in `Epic_Files_Upload_State_Store` at once, so a retry reuses it instead of creating a second one. After an unclear failure the retry first searches Applied for it, in every file status (Applied's list returns only `OK` files unless asked). A reused attachment that is `OK` is done; `PENDING` gets a new upload URL; `UNAVAILABLE` (created, file never arrived; Applied refuses a new upload URL for it) is set inactive and replaced with a new one.
4. Stream the file from Salesforce (`/connect/files/{id}/content?versionNumber=n`, which sends `Content-Length`) to the signed `uploadUrl` (`PUT`, `application/octet-stream`, no `Content-Length` header of our own: setting one makes the HTTP connector buffer the whole file), never in memory, within `files.upload.timeoutMs` (60 minutes), then wait for Applied's file status `OK` (`QUARANTINED`: held at once, an assumption: Applied doesn't document it).
5. Policy only: add the attachment to every line of the policy (`GET /epic/policy/v2/lines?policy=`, then `POST /lines/{lineId}/additional-attachments { attachment }`), skipping a line that already has it. Epic's policy screen lists files only under a line's Additional Attachments; `attachTo POLICY` alone doesn't put them there. Needs Epic Aug 2026 or later and the scope `epic/additional-attachments`. A failure here is short-term: the retry adds it. When the tries run out, the file is already in Applied, so it is held as `POLICY_LINES_FAILED` and its upload state (the attachment id) is kept for `files.upload.stateDays` (14): an admin resend skips the create and the bytes and only redoes this step. The same goes for a failed save of Epic Received after this point.
6. Epic Send Status = Epic Received, delete the Content Document (it goes to the Recycle Bin like any delete), set the file's open `Log__c` row to Resolved. A later call for a file already sent and deleted does nothing.

One scheduled job, the sweep, runs every 5 minutes (`files.upload.sweepMinutes`). It queries Salesforce for files still at Sending to Epic or Epic Received and sends those that are due. A short-term failure waits 5, 10, 15, 20, then 30 minutes before the next try (`files.upload.retryWaitMinutes`, stored per file in `Epic_Files_Upload_State_Store`, so it survives a restart); after the last, the file is held: Send Failed and its `Log__c` row Parked (`UPLOAD_PARKED`). Permanent failures (folder or record missing, Applied rejects or quarantines the file) are held at once (`FOLDER_REFUSED`, `TARGET_NOT_FOUND`, `FILE_REJECTED`). The sweep also picks up lost calls, restarts and failed deletes, and an admin resend (status set back to Sending to Epic) starts a fresh run and sets the row back to New with Resent By / Resent At. One `Log__c` row per file, keyed on `ht_Content_Version_Id__c` and shared with the upload service. Ids and codes only, plus Applied's reason when it refused a call (the field messages of its 400 reply, such as "Invalid file extension", in the message and in Details as "Applied Epic reason"; the file's name and title are taken out).

The connector would load the whole file into memory (base64 over SOAP), so the file's data comes through the REST API as a stream instead, with a token from the same JWT login (`salesforce-rest-token`, signed by `yp.integration.SalesforceJwt` with the connector's key). Files up to 2 GB never sit in memory: the Salesforce REST and Applied storage request configs use `streamResponse="true"`, without which the requester reads the whole response into heap (a 200 MB file ran `mule.nano` out of memory). Settings: `files.upload.*` and `salesforce.apiVersion` in each env yaml.

**One app per org**: the send reads the file back from Salesforce, and an app logs in to one org only, so YPHTDEV1 uses `yp-mulesoft-dev` and YPUAT uses `yp-mulesoft-uat`. Don't run the app locally against YPHTDEV1 while `yp-mulesoft-dev` is running: both sweeps would pick up the same files, and their locks are not shared.

**Postman** (`postman/`): `yp-integration.postman_collection.json` covers every files case in order (supported files, download-only types, files without a download link, access checks, list and paging), the PAN:29619 test cases, the uploads (folder `Uploads (PAN:29620)`: its description has the steps and the Apex that creates a test file), plus health and the connection test. Environments: Local (your machine), Dev (`yp-mulesoft-dev`, YPHTDEV1 record Ids) and UAT (`yp-mulesoft-uat`, YPUAT record Ids). Fill in `client_id` / `client_secret` (the "Salesforce UAT" client app; ask Stefan) in Postman, never in the files. Locally any value works. The Applied Epic test Ids are collection variables; `docs/applied-epic-files.md` in the YP-Salesforce repo explains them.

## What Salesforce does differently for the integration user

The integration user holds the custom permission `Bypass_Automation`, so it skips most Opportunity automation: 27 flows check it in their entry condition, and Erie / Ramsey check it at the start of each path. The 8 flows that keep data correct still run for it.

Not covered:
- The `OpportunityTrigger` Apex check isn't built.
- The managed-package triggers (DOZISF, tdc_tsw, webm) can't be bypassed.

Things the field mapping has to handle:
- **Campaign**: send `Campaign__c` on new Personal Lines / Commercial Lines / ARO / Winback opportunities. The default-campaign flow no longer fills it for this user, and a validation rule requires it.
- **Winback Enrolled Date**: not stamped for this user, so Winback follow-ups won't queue.
- **Lead conversion**: the user can't convert leads (the Integration license can't hold Edit Task).
- **Contacts**: creating them needs BenefitsGuide object access (the `bgxx` ContactTrigger checks it).

## After cloning

The `{env}-secure.yaml` files are in the repo, already encrypted, so you don't edit them. Three things are deliberately not in git; get them from Stefan through a secure channel:

1. **Anypoint access**: a login to the YourPolicy Anypoint org in Studio. The API spec is downloaded from Exchange when the project builds.
2. **Keystores**: copy `yp_private_{env}.jks` and `yp-https-{env}.p12` into `src/main/resources/keystores/`. Originals are in `~/.yp-secrets/mulesoft/<env>/` on Stefan's machine.
3. **`mule.key`** for each environment you want to run. It decrypts that environment's secure file.

Then in Studio: File > Import > Anypoint Studio > Anypoint Studio project from File System, and set the Run Configuration as below.

## Run locally

- **Studio**: Run Configuration > Environment: `mule.env=local`, `mule.key=<local key>`. VM argument: `-Danypoint.platform.gatekeeper=disabled`.
- **Autodiscovery**: comment out `api-gateway:autodiscovery` in `global.xml` for a local run, and uncomment it before you commit or deploy.
- **Terminal**: `~/AnypointStudio/tools/yp-run.sh start [env]` | `stop` | `log`. It reads `MULE_KEY_<ENV>` from the environment.
- **Check**: `curl -k https://localhost:8081/api/health`

## Deploy

1. Autodiscovery uncommented, then `mvn clean package -DskipTests`.
2. Upload `target/*-mule-application.jar` as a new version of the app in Runtime Manager, from Studio or through the Anypoint connected app "YP CLI" (Exchange + Runtime Manager APIs).
3. The app's properties stay as they are: `mule.env=<env>`, plus protected `mule.key`, `anypoint.platform.client_id` and `anypoint.platform.client_secret`. Last-Mile Security on, persistent Object Store on. New apps need a runtime still in standard support (4.12 ended on 2026-11-03; `yp-mulesoft-dev` runs 4.13).
4. After a deploy that touches files: a preview link still opens at 4 minutes and gives 404 after about 6; a download link gives 404 on the second open.

## Where the secrets live

All under `~/.yp-secrets/mulesoft/`, never in this folder or any repo:

| Item | What it holds |
|---|---|
| `mule-keys.env` | `mule.key` per env |
| `<env>/` | Keystore backups and certificates |
| `yp-integration-credentials.md` | Connection values per environment (consumer keys, API Manager client app, URLs) |
| `jwt-test.sh` | JWT login test script |

## Open items

- Applied Epic production credentials (after the AC6 designation).
- Files: preview size limit sign-off; 20 s Applied timeout from PAN:29619 not set yet (30 s today).
- Audit and error rows for YPHTDEV1 calls land in YPUAT, and YPUAT needs Log__c and PAN:29621 (YP_Log_Writer) before they are accepted.
- IP restriction (AC3).
- Prod: integration user, key pair + certificate, External Client App, CloudHub app, API Manager instance.
- Object/field permissions + API Integration PSL for the integration user, once the field mapping is agreed.

Salesforce-side detail and deploy history: `deploy/stories/PAN-10404.md` and `docs/project/fs5-build-plan.md` in the YourPolicy Salesforce repo.
