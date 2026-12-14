%dw 2.0
// Helpers for epic-files.xml (Applied Epic files: list, link, download).
import encodeURIComponent from dw::core::URL
import some, drop, take from dw::core::Arrays

// Salesforce record type -> Applied Epic attachments filter. Null = not supported.
fun filterParam(epicType) =
    { Client: "account", Opportunity: "opportunity", Policy: "policy" }[epicType default ""]

// Applied Epic path of one record, used to tell an unknown record (404) from one with no files.
fun recordPath(epicType, epicId) =
    ({ Client: "/epic/client/v1/clients/", Opportunity: "/epic/opportunity/v1/opportunities/", Policy: "/epic/policy/v2/policies/" }[epicType default ""] default "") ++ (epicId default "")

// Applied Epic sends file.name as the original path (C:\Users\...\x.docx, \\server\...\x.pdf, a/b.docx).
// Keep only the last part, so no local paths reach the browser or the log.
fun fileName(path) = ((path default "") splitBy /[\\\/]/ filter (not isBlank($)))[-1] default ""

// Name for the saved file: Applied's name plus its extension when the name lacks it ("Agenda" + eml -> "Agenda.eml").
fun downloadName(name, ext) =
    if (isBlank(ext) or (lower(name default "") endsWith ("." ++ lower(ext)))) name
    else name ++ "." ++ ext

fun isPreviewType(ext, previewTypes) =
    ((previewTypes splitBy ",") map trim(lower($))) contains lower(ext default "")

// Over the preview size limit. previewMaxBytes 0 = no limit.
fun isTooLarge(size, previewMaxBytes) = (previewMaxBytes > 0) and (size > previewMaxBytes)

// Over the size where opening may be slow. largeFileBytes 0 = never.
fun isLargeFile(size, largeFileBytes) = (largeFileBytes > 0) and (size > largeFileBytes)

// Words for Applied Epic attachedTo types. Others are shown as their type in plain words.
var linkTypeLabels = {
    POLICY: "Policy",
    LINE: "Line",
    OPPORTUNITY: "Opportunity",
    CLAIM: "Claim",
    CERTIFICATE: "Certificate",
    EVIDENCE: "Evidence",
    QUOTE: "Quote",
    SERVICE: "Service",
    CARRIER_SUBMISSION: "Carrier submission",
    MARKETING_SUBMISSION: "Marketing submission",
    CANCELLATION: "Cancellation",
    RECONCILIATION: "Reconciliation",
    GOVERNMENT_RECONCILIATION: "Government reconciliation",
    DISBURSEMENT: "Disbursement"
}

fun linkTypeLabel(linkType) = do {
    var t = upper(linkType default "")
    var words = lower(t) replace "_" with " "
    ---
    linkTypeLabels[t] default (
        if (isBlank(words)) "Other"
        else upper(words[0]) ++ (if (sizeOf(words) > 1) words[1 to -1] else "")
    )
}

// One link as "<type> <description>". Applied Epic starts some descriptions with the type already
// ("Opportunity - Renewal 2027"); that start is dropped so the type is not shown twice.
fun linkText(link) = do {
    var label = linkTypeLabel(link."type")
    var description = trim(link.description default "")
    var rest = if (lower(description) startsWith lower(label ++ " - ")) trim(description[sizeOf(label) + 3 to -1] default "")
        else if (lower(description) == lower(label)) ""
        else description
    ---
    trim(label ++ " " ++ rest)
}

// What the file is attached to in Applied Epic, from the list reply itself (no extra call):
// "Policy FSF16738141 001 - Prop", several joined with ", "; "Activity" or "Client" when that is all.
fun linkedTo(attachedTos) = do {
    var links = attachedTos default []
    var named = links filter (not (["ACCOUNT", "ACTIVITY"] contains upper($."type" default "")))
        map linkText($)
    ---
    if (not isEmpty(named)) ((named distinctBy $) map ($ as String)) joinBy ", "
    else if (links some ((l) -> upper(l."type" default "") == "ACTIVITY")) "Activity"
    else "Client"
}

// Applied Epic attachment -> file row for the files component.
fun toFile(att, previewMaxBytes, previewTypes, largeFileBytes) = do {
    var file = att.file default {}
    var size = (file.size default 0) as Number
    var ext = lower((file.extension default "") replace /^\./ with "")
    var available = file.status == "OK"
    ---
    {
        id: att.id,
        name: if (isBlank(fileName(file.name))) (att.description default "") else fileName(file.name),
        "type": ext,
        sizeBytes: size,
        description: att.description default "",
        attachedDate: att.attachedOn default "",
        folderId: att.folder default "",
        available: available,
        tooLarge: isTooLarge(size, previewMaxBytes),
        // What /files/link would accept with mode=preview: available, a preview type (PDF or image), not too large.
        canPreview: available and isPreviewType(ext, previewTypes) and (not isTooLarge(size, previewMaxBytes)),
        largeFile: isLargeFile(size, largeFileBytes),
        linkedTo: linkedTo(att.attachedTos),
        importantPolicyDocument: (att.importantPolicyDocument default false) == true
    }
}


// The file must be on the Applied Epic record the producer is on.
// Client: the attachment's account. Opportunity / Policy: one of its attachedTos.
fun belongsTo(att, epicType, epicId) =
    if (epicType == "Client") (att.account default "") == epicId
    else ((att.attachedTos default []) some ((t) -> upper(t."type" default "") == upper(epicType) and t.id == epicId))

// Expected Applied Epic failures -> result code for the component. Anything else: UNAVAILABLE.
fun failureCode(err) =
    if ((err.errorType.namespace == "HTTP") and (["NOT_FOUND", "BAD_REQUEST"] contains (err.errorType.identifier default ""))) "NOT_FOUND"
    else "UNAVAILABLE"

// Content types we send. Anything else goes out as application/octet-stream (download only).
var contentTypes = {
    pdf: "application/pdf",
    png: "image/png",
    jpg: "image/jpeg",
    jpeg: "image/jpeg",
    gif: "image/gif",
    tif: "image/tiff",
    tiff: "image/tiff",
    txt: "text/plain",
    csv: "text/csv",
    doc: "application/msword",
    docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    xls: "application/vnd.ms-excel",
    xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    ppt: "application/vnd.ms-powerpoint",
    pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    msg: "application/vnd.ms-outlook",
    eml: "message/rfc822",
    zip: "application/zip"
}

fun contentType(ext) = contentTypes[lower(ext default "")] default "application/octet-stream"

// Quotes, backslashes and line breaks out; non-ASCII becomes _ in the plain filename (the full name goes in filename*).
fun contentDisposition(kind, name) = do {
    var clean = (name default "file") replace /["\\\r\n]/ with ""
    var ascii = clean replace /[^\x20-\x7E]/ with "_"
    ---
    kind ++ "; filename=\"" ++ ascii ++ "\"; filename*=UTF-8''" ++ encodeURIComponent(clean)
}

// Response headers for GET /download/{token}.
// Preview: inline, framed only by the environment's Lightning domains; images also sandboxed.
// Download: attachment, framed only by the same domains, so the page can save it through a hidden frame.
fun responseHeaders(link, frameAncestors) = do {
    var preview = link.mode == "preview"
    var isImage = contentType(link.extension) startsWith "image/"
    ---
    {
        "Content-Type": if (preview or contentTypes[lower(link.extension default "")] != null) contentType(link.extension) else "application/octet-stream",
        "Content-Disposition": contentDisposition(if (preview) "inline" else "attachment", link.name),
        "Content-Security-Policy": "frame-ancestors " ++ frameAncestors ++ (if (preview and isImage) "; sandbox" else ""),
        "X-Content-Type-Options": "nosniff",
        "Cache-Control": "no-store",
        "Referrer-Policy": "no-referrer"
    }
}

// ============================================================ Folder tree, counts, file pages, search (epic-files-browse.xml)

// Applied Epic folder -> { id, name, parentId }. parentFolder is an id, or an object when embedded.
fun toFolder(f) = {
    id: f.id,
    name: f.name default "",
    parentId: if (f.parentFolder is Object) (f.parentFolder.id default "") else (f.parentFolder default "")
}

// Folders by id, for path lookups.
fun folderIndex(folders) = { ((folders default []) map { ($.id): $ }) }

// Names from the top folder down to this one. A missing parent or a loop ends the path.
fun pathNames(id, byId, seen) =
    if (isBlank(id) or (seen contains id) or (byId[id] == null)) []
    else pathNames(byId[id].parentId, byId, seen << id) << (byId[id].name default "")

// "Claims › Photos". Blank for a folder Applied Epic does not list.
fun folderPath(id, byId) = pathNames(id, byId, []) joinBy " › "

// Folder row for the component: its path and whether it has sub folders, from the full folder list.
fun folderRow(f, allFolders, byId) = {
    id: f.id,
    name: f.name,
    parentId: f.parentId,
    path: if (isBlank(folderPath(f.id, byId))) f.name else folderPath(f.id, byId),
    hasChildren: (allFolders default []) some ((c) -> c.parentId == f.id)
}

// File row plus the path of its folder (blank when the file has no folder).
fun toFileWithPath(att, byId, previewMaxBytes, previewTypes, largeFileBytes) = do {
    var row = toFile(att, previewMaxBytes, previewTypes, largeFileBytes)
    ---
    row ++ { folderPath: if (isBlank(row.folderId)) "" else folderPath(row.folderId, byId) }
}

// Important policy documents come first. One page of offset/limit over [flagged files] ++ [other files]:
// how many flagged files it takes from offset, and the offset and count of the other files after them.
fun pageSplit(importantCount: Number, offset: Number, limit: Number) = do {
    var left = importantCount - offset
    var fromImportant = if (left <= 0) 0 else if (left > limit) limit else left
    ---
    {
        importantTake: fromImportant,
        otherOffset: if (offset > importantCount) offset - importantCount else 0,
        otherTake: limit - fromImportant
    }
}

// The page's rows: the flagged files from offset, then the first otherTake of otherRows (read from otherOffset).
fun stitchPage(importantRows, otherRows, offset, split) =
    (((importantRows default []) drop offset) take split.importantTake) ++ ((otherRows default []) take split.otherTake)

// Search: name or description contains the text, ignoring case.
fun fileMatches(row, needle) =
    (lower(row.name default "") contains needle) or (lower(row.description default "") contains needle)

// Applied Epic folder and attachment ids: letters, digits and dashes.
fun isId(value) = (value default "") matches /^[A-Za-z0-9\-]{1,64}$/

// An Applied Epic attachment id: a UUID, nothing before or after it.
fun isUuid(value) = (value is String) and (value matches /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/)

// The folder id of an Applied Epic attachment (an id, or an object when embedded); blank when it has no folder.
fun attachmentFolderId(att) = if (att.folder is Object) (att.folder.id default "") else (att.folder default "")

// Whole number from a request field, or the default.
fun wholeNumber(value, fallback) = do {
    var text = (value default "") as String
    ---
    if (text matches /^\d{1,9}$/) (text as Number) else fallback
}

// ============================================================ Uploads (epic-files-upload.xml)

// Salesforce target type -> attachTo.type of a new Applied Epic attachment. Null = not supported.
fun attachToType(epicType) = { Client: "ACCOUNT", Opportunity: "OPPORTUNITY", Policy: "POLICY" }[epicType default ""]

// Description of the new attachment: the Salesforce title as it is, at most 125 characters (Applied's limit),
// trimmed after the cut so it matches what Applied stores.
fun uploadDescription(title) = do {
    var t = trim(title default "")
    ---
    trim(if (sizeOf(t) > 125) t[0 to 124] else t)
}

// File name Applied Epic stores: the title plus its extension, at most 255 characters (Applied's limit).
// A longer name keeps its extension: the title part is shortened. Characters Windows refuses in file names
// (\ / : * ? " < > |) become "-".
fun uploadFileName(title, ext) = do {
    var e = lower(ext default "")
    var t = trim((title default "") replace /[\\\/:*?"<>|]/ with "-")
    var n = downloadName(t, e)
    // The title without the extension it may already end with.
    var stem = if (isBlank(e) or not (lower(t) endsWith ("." ++ e))) t else t[0 to (sizeOf(t) - sizeOf(e) - 2)]
    var keep = 255 - (if (isBlank(e)) 0 else sizeOf(e) + 1)
    ---
    if (sizeOf(n) <= 255) n
    else if (isBlank(e) or keep < 1) n[0 to 254]
    else trim(stem[0 to keep - 1]) ++ "." ++ e
}

// Retry waits, "5,10,15,20,30" -> [5, 10, 15, 20, 30]. One retry per value.
fun retryWaits(waits) = ((waits default "") splitBy ",") map trim($) filter (not isBlank($)) map ($ as Number)

fun retryCount(waits) = sizeOf(retryWaits(waits))

// Minutes to wait after failed attempt n (1-based): the n-th value of the list.
fun retryWaitMinutes(attempt, waits) = retryWaits(waits)[attempt - 1] default 0

// UTC timestamp Salesforce SOQL and Applied Epic filters accept.
fun utc(dt) = (dt >> "UTC") as String { format: "yyyy-MM-dd'T'HH:mm:ss'Z'" }

// Why Applied Epic refused a call, from its error reply: the field messages ("Invalid file extension"), else its
// detail. At most 500 characters. The file's name and title are taken out, so the reason can go in Log__c.
fun appliedReason(reply, fileName, title) = do {
    var fields = ((if (reply is Object) (reply.additionalDetails default []) else []) default [])
        map ((if ($ is Object) ($.description default "") else "") as String) filter (not isBlank($))
    var text = if (not isEmpty(fields)) (fields joinBy "; ")
        else if (reply is Object) ((reply.detail default reply.message default reply.title default "") as String)
        else ""
    var clean = ([fileName default "", title default ""] filter (sizeOf($) > 2))
        reduce ((name, acc = text) -> acc replace name with "[file name]")
    ---
    if (sizeOf(clean) > 500) clean[0 to 499] else clean
}

// A failed send -> { permanent, code }. Permanent: Applied Epic will never take the file, so no retries.
// step = what was running: read | check | create | upload | confirm.
fun uploadFailure(err, step) = do {
    var errorNamespace = err.errorType.namespace default ""
    var errorId = err.errorType.identifier default ""
    var status = (err.errorMessage.attributes.statusCode default 0) as Number
    ---
    if (errorNamespace == "FILES" and (["FOLDER_REFUSED", "FILE_REJECTED", "TARGET_NOT_FOUND"] contains errorId)) { permanent: true, code: errorId }
    else if (errorNamespace == "HTTP" and (["create", "upload"] contains step) and ([400, 404, 409, 412, 413, 415, 422] contains status)) { permanent: true, code: "FILE_REJECTED" }
    else { permanent: false, code: "UPLOAD_RETRY" }
}
