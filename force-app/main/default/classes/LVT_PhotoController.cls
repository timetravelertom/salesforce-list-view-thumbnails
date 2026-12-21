/**
 * List View Thumbnails: loads and saves a record's photos for the Update Photo action.
 *
 * Photo slots: a record can have several photos (front, back, label...). Each slot is a Text(18)
 * field that holds the ContentVersion Id of the chosen image, and a formula field turns it into an IMAGE().
 * Slot fields are found by name:
 *   LVT_Photo_Version_Id__c           the main photo
 *   LVT_Photo_<Slot>_Version_Id__c    more photos, e.g. LVT_Photo_Back_Version_Id__c
 * The Update Photo button finds them automatically, so one button handles every slot on an object.
 *
 * Everything runs as the current user: they only see files they can see, and saving requires edit
 * access to the record and to each photo field being changed.
 */
public with sharing class LVT_PhotoController {

    public static final String MAIN_PHOTO_FIELD = 'LVT_Photo_Version_Id__c';

    // LVT_Photo_Version_Id__c, or LVT_Photo_<letters and digits>_Version_Id__c
    private static final Pattern SLOT_FIELD = Pattern.compile('(?i)^LVT_Photo(_[A-Za-z][A-Za-z0-9]*)?_Version_Id__c$');

    // ContentDocument.FileType values that browsers can show as images.
    public static final Set<String> IMAGE_TYPES = new Set<String>{ 'JPG', 'JPEG', 'PNG', 'GIF', 'BMP', 'WEBP' };

    public class ImageOption {
        @AuraEnabled public Id versionId;
        @AuraEnabled public Id documentId;
        @AuraEnabled public String title;
        @AuraEnabled public String fileType;
        @AuraEnabled public Datetime createdDate;
    }

    public class Slot {
        @AuraEnabled public String fieldApiName;
        @AuraEnabled public String label;               // e.g. "Photo", "Back Photo"
        @AuraEnabled public Boolean canEdit = false;
        @AuraEnabled public String currentVersionId;    // photo shown now, if any
        @AuraEnabled public Id currentDocumentId;       // the file it belongs to, if it can be found
        // none: no photo. ok: the photo's file is attached to this record.
        // missing: the file was deleted, or the user can't see it.
        // detached: the file exists but is no longer attached to this record.
        @AuraEnabled public String currentStatus = 'none';
    }

    public class PhotoState {
        @AuraEnabled public String objectLabel;
        @AuraEnabled public Boolean fieldReady = false; // the object has at least one photo slot
        @AuraEnabled public List<Slot> slots = new List<Slot>();
        @AuraEnabled public List<ImageOption> images = new List<ImageOption>();
    }

    /** Everything the Update Photo window needs: each slot's current photo and the record's image files. */
    @AuraEnabled
    public static PhotoState getState(Id recordId) {
        PhotoState state = new PhotoState();
        Schema.DescribeSObjectResult objectInfo = recordId.getSObjectType().getDescribe();
        state.objectLabel = objectInfo.getLabel();

        List<Schema.DescribeFieldResult> fields = slotFields(objectInfo);
        if (fields.isEmpty()) {
            return state;
        }
        state.fieldReady = true;

        // Current values of the slots this user can read
        List<String> readable = new List<String>();
        for (Schema.DescribeFieldResult f : fields) {
            if (f.isAccessible()) {
                readable.add(f.getName());
            }
        }
        SObject record = null;
        if (!readable.isEmpty()) {
            List<SObject> rows = Database.query(
                'SELECT ' + String.join(readable, ', ') + ' FROM ' + objectInfo.getName() + ' WHERE Id = :recordId',
                AccessLevel.USER_MODE
            );
            record = rows.isEmpty() ? null : rows[0];
        }

        Set<Id> currentIds = new Set<Id>();
        for (Schema.DescribeFieldResult f : fields) {
            Slot slot = new Slot();
            slot.fieldApiName = f.getName();
            slot.label = slotLabel(f);
            slot.canEdit = objectInfo.isUpdateable() && f.isUpdateable();
            if (record != null && f.isAccessible()) {
                slot.currentVersionId = (String) record.get(f.getName());
                Id cvId = toId(slot.currentVersionId);
                if (cvId != null) {
                    currentIds.add(cvId);
                }
            }
            state.slots.add(slot);
        }

        // Which file each current photo belongs to (deleted files, and files the user can't see, aren't found)
        Map<String, Id> documentByVersion = new Map<String, Id>();
        if (!currentIds.isEmpty()) {
            for (ContentVersion cv : [
                SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id IN :currentIds WITH USER_MODE
            ]) {
                documentByVersion.put(String.valueOf(cv.Id).left(15), cv.ContentDocumentId);
            }
        }

        // Files attached to the record; the images among them are offered, newest first
        Set<Id> attachedDocuments = new Set<Id>();
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileType,
                   ContentDocument.LatestPublishedVersionId, ContentDocument.CreatedDate
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :recordId
            WITH USER_MODE
            ORDER BY ContentDocument.CreatedDate DESC
        ]) {
            attachedDocuments.add(link.ContentDocumentId);
            if (!IMAGE_TYPES.contains(link.ContentDocument.FileType)) {
                continue;
            }
            ImageOption option = new ImageOption();
            option.versionId = link.ContentDocument.LatestPublishedVersionId;
            option.documentId = link.ContentDocumentId;
            option.title = link.ContentDocument.Title;
            option.fileType = link.ContentDocument.FileType;
            option.createdDate = link.ContentDocument.CreatedDate;
            state.images.add(option);
        }

        for (Slot slot : state.slots) {
            if (String.isBlank(slot.currentVersionId)) {
                continue;
            }
            slot.currentDocumentId = documentByVersion.get(slot.currentVersionId.left(15));
            if (slot.currentDocumentId == null) {
                slot.currentStatus = 'missing';
            } else if (!attachedDocuments.contains(slot.currentDocumentId)) {
                slot.currentStatus = 'detached';
            } else {
                slot.currentStatus = 'ok';
            }
        }
        return state;
    }

    /**
     * Saves one or more slots at once. Keys are photo field API names; a value is the ContentVersion Id
     * of a file attached to the record, or null to remove that photo. The latest version of each
     * chosen file is always stored. Returns the values saved.
     */
    @AuraEnabled
    public static Map<String, String> savePhotos(Id recordId, Map<String, String> photos) {
        Schema.DescribeSObjectResult objectInfo = recordId.getSObjectType().getDescribe();
        if (photos == null || photos.isEmpty()) {
            return new Map<String, String>();
        }

        // Only real slot fields may be written, whatever the caller sends.
        Map<String, Schema.DescribeFieldResult> slotsByName = new Map<String, Schema.DescribeFieldResult>();
        for (Schema.DescribeFieldResult f : slotFields(objectInfo)) {
            slotsByName.put(f.getName().toLowerCase(), f);
        }
        if (slotsByName.isEmpty()) {
            throw error('List View Thumbnails is not set up on ' + objectInfo.getLabel()
                + '. It needs a Text(18) field named ' + MAIN_PHOTO_FIELD + '.');
        }

        // Validate the chosen files: they must exist, be visible to the user, and be attached to this record.
        Set<Id> versionIds = new Set<Id>();
        for (String fieldName : photos.keySet()) {
            if (!slotsByName.containsKey(fieldName.toLowerCase())) {
                throw error(fieldName + ' is not a photo field on ' + objectInfo.getLabel() + '.');
            }
            Id versionId = toId(photos.get(fieldName));
            if (String.isNotBlank(photos.get(fieldName)) && versionId == null) {
                throw error('That file was not found, or you do not have access to it.');
            }
            if (versionId != null) {
                versionIds.add(versionId);
            }
        }
        Map<Id, ContentVersion> versions = new Map<Id, ContentVersion>([
            SELECT Id, ContentDocumentId, ContentDocument.LatestPublishedVersionId
            FROM ContentVersion WHERE Id IN :versionIds WITH USER_MODE
        ]);
        Set<Id> attachedDocuments = new Set<Id>();
        if (!versions.isEmpty()) {
            Set<Id> documentIds = new Set<Id>();
            for (ContentVersion cv : versions.values()) {
                documentIds.add(cv.ContentDocumentId);
            }
            for (ContentDocumentLink link : [
                SELECT ContentDocumentId FROM ContentDocumentLink
                WHERE ContentDocumentId IN :documentIds AND LinkedEntityId = :recordId
            ]) {
                attachedDocuments.add(link.ContentDocumentId);
            }
        }

        SObject record = recordId.getSObjectType().newSObject(recordId);
        Map<String, String> saved = new Map<String, String>();
        for (String fieldName : photos.keySet()) {
            Schema.DescribeFieldResult field = slotsByName.get(fieldName.toLowerCase());
            Id versionId = toId(photos.get(fieldName));
            String newValue = null;
            if (versionId != null) {
                ContentVersion cv = versions.get(versionId);
                if (cv == null) {
                    throw error('That file was not found, or you do not have access to it.');
                }
                if (!attachedDocuments.contains(cv.ContentDocumentId)) {
                    throw error('That file is not attached to this record.');
                }
                newValue = String.valueOf(cv.ContentDocument.LatestPublishedVersionId);
            }
            record.put(field.getName(), newValue);
            saved.put(field.getName(), newValue);
        }

        try {
            Database.update(record, AccessLevel.USER_MODE);
        } catch (Exception e) {
            throw error('The photo could not be saved: ' + e.getMessage());
        }
        return saved;
    }

    /** The object's photo slot fields: the main photo first, then the others by label. */
    public static List<Schema.DescribeFieldResult> slotFields(Schema.DescribeSObjectResult objectInfo) {
        Schema.DescribeFieldResult main = null;
        Map<String, Schema.DescribeFieldResult> others = new Map<String, Schema.DescribeFieldResult>();
        for (Schema.SObjectField token : objectInfo.fields.getMap().values()) {
            Schema.DescribeFieldResult f = token.getDescribe();
            if (!isSlotField(f)) {
                continue;
            }
            if (f.getName().equalsIgnoreCase(MAIN_PHOTO_FIELD)) {
                main = f;
            } else {
                others.put(f.getLabel().toLowerCase() + '|' + f.getName(), f);
            }
        }
        List<String> keys = new List<String>(others.keySet());
        keys.sort();
        List<Schema.DescribeFieldResult> result = new List<Schema.DescribeFieldResult>();
        if (main != null) {
            result.add(main);
        }
        for (String key : keys) {
            result.add(others.get(key));
        }
        return result;
    }

    /** A photo slot: named by the convention and a Text field of length 18 or more (not a formula). */
    public static Boolean isSlotField(Schema.DescribeFieldResult f) {
        return SLOT_FIELD.matcher(f.getName()).matches()
            && f.getType() == Schema.DisplayType.STRING
            && f.getLength() >= 18
            && !f.isCalculated();
    }

    // "Back Photo Version Id" -> "Back Photo"
    private static String slotLabel(Schema.DescribeFieldResult f) {
        String label = f.getLabel().trim();
        if (label.toLowerCase().endsWith(' version id')) {
            label = label.left(label.length() - ' version id'.length()).trim();
        }
        return String.isBlank(label) ? 'Photo' : label;
    }

    // The fields are plain text, so someone could have typed anything into them.
    private static Id toId(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            return Id.valueOf(value);
        } catch (Exception e) {
            return null;
        }
    }

    private static AuraHandledException error(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
