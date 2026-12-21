/**
 * List View Thumbnails: when someone uploads a new version of a file that is one of a record's photos,
 * moves that photo to the new version. Every photo slot on the record is checked.
 *
 * Runs without sharing on purpose: the person uploading may be able to edit the file but not the
 * record. Whoever may replace the file is replacing the photo. This is described in the README and
 * on the setup page. Only photo fields change, and only those that pointed at an older version of
 * the same file.
 */
public without sharing class LVT_VersionHandler {

    public static void handleNewVersions(List<ContentVersion> newVersions) {
        Map<Id, Id> latestByDocument = new Map<Id, Id>();
        for (ContentVersion cv : newVersions) {
            if (cv.ContentDocumentId != null) {
                latestByDocument.put(cv.ContentDocumentId, cv.Id);
            }
        }
        if (latestByDocument.isEmpty()) {
            return;
        }

        // Earlier versions of the same files. A brand-new file has none, so nothing more happens.
        Map<String, Id> documentByOldVersion = new Map<String, Id>();
        for (ContentVersion old : [
            SELECT Id, ContentDocumentId FROM ContentVersion
            WHERE ContentDocumentId IN :latestByDocument.keySet()
              AND Id NOT IN :new Map<Id, ContentVersion>(newVersions).keySet()
        ]) {
            String id18 = String.valueOf(old.Id);
            documentByOldVersion.put(id18, old.ContentDocumentId);
            documentByOldVersion.put(id18.left(15), old.ContentDocumentId);
        }
        if (documentByOldVersion.isEmpty()) {
            return;
        }

        // Records the files are attached to, grouped by object
        Map<Schema.SObjectType, Set<Id>> recordIdsByType = new Map<Schema.SObjectType, Set<Id>>();
        for (ContentDocumentLink link : [
            SELECT LinkedEntityId FROM ContentDocumentLink
            WHERE ContentDocumentId IN :latestByDocument.keySet()
        ]) {
            Schema.SObjectType objectType = link.LinkedEntityId.getSObjectType();
            if (!recordIdsByType.containsKey(objectType)) {
                recordIdsByType.put(objectType, new Set<Id>());
            }
            recordIdsByType.get(objectType).add(link.LinkedEntityId);
        }

        Set<String> oldVersionKeys = documentByOldVersion.keySet();
        List<SObject> updates = new List<SObject>();
        // One query per object type the files are attached to (usually one or two).
        for (Schema.SObjectType objectType : recordIdsByType.keySet()) {
            Schema.DescribeSObjectResult objectInfo = objectType.getDescribe();
            List<String> fieldNames = new List<String>();
            for (Schema.DescribeFieldResult f : LVT_PhotoController.slotFields(objectInfo)) {
                fieldNames.add(f.getName());
            }
            if (fieldNames.isEmpty()) {
                continue;
            }
            List<String> conditions = new List<String>();
            for (String name : fieldNames) {
                conditions.add(name + ' IN :oldVersionKeys');
            }
            Set<Id> recordIds = recordIdsByType.get(objectType);
            for (SObject record : Database.query(
                'SELECT Id, ' + String.join(fieldNames, ', ') + ' FROM ' + objectInfo.getName()
                + ' WHERE Id IN :recordIds AND (' + String.join(conditions, ' OR ') + ')',
                AccessLevel.SYSTEM_MODE
            )) {
                SObject change = objectType.newSObject(record.Id);
                Boolean changed = false;
                for (String name : fieldNames) {
                    Id documentId = documentByOldVersion.get((String) record.get(name));
                    if (documentId != null) {
                        change.put(name, String.valueOf(latestByDocument.get(documentId)));
                        changed = true;
                    }
                }
                if (changed) {
                    updates.add(change);
                }
            }
        }

        // Partial success: a record that can't be saved (for example, a validation rule) must not
        // block the file upload itself.
        if (!updates.isEmpty()) {
            Database.update(updates, false, AccessLevel.SYSTEM_MODE);
        }
    }
}
