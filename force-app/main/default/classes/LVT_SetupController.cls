/**
 * List View Thumbnails: data for the setup page. Lists objects an admin can enable, and reports
 * whether an object already has the fields a photo slot needs. It only reads object definitions;
 * it never changes setup.
 */
public with sharing class LVT_SetupController {

    public static final String MAIN_THUMBNAIL_FIELD = 'LVT_Thumbnail__c';
    private static final Pattern SLOT_NAME = Pattern.compile('^[A-Za-z][A-Za-z0-9]{0,18}$');

    // Standard objects people commonly attach photos to. Custom objects are always offered.
    private static final Set<String> STANDARD_OBJECTS = new Set<String>{
        'Account', 'Asset', 'Campaign', 'Case', 'Contact', 'Contract', 'Lead', 'Location',
        'Opportunity', 'Order', 'Product2', 'WorkOrder'
    };

    public class Option {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
        Option(String label, String value) {
            this.label = label;
            this.value = value;
        }
    }

    public class Status {
        @AuraEnabled public String objectLabel;
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String photoFieldApiName;
        @AuraEnabled public String thumbnailFieldApiName;
        @AuraEnabled public Boolean photoFieldExists = false;
        @AuraEnabled public Boolean photoFieldValid = false;
        @AuraEnabled public String photoFieldProblem;
        @AuraEnabled public Boolean thumbnailFieldExists = false;
        @AuraEnabled public Boolean thumbnailFieldValid = false;
        @AuraEnabled public String thumbnailFieldProblem;
        @AuraEnabled public List<String> existingSlots = new List<String>(); // labels of photo slots already set up
    }

    @AuraEnabled(cacheable=true)
    public static List<Option> getObjects() {
        List<Option> options = new List<Option>();
        for (Schema.SObjectType objectType : Schema.getGlobalDescribe().values()) {
            Schema.DescribeSObjectResult info = objectType.getDescribe(SObjectDescribeOptions.DEFERRED);
            String name = info.getName();
            Boolean candidate = info.isCustom() ? name.endsWith('__c') : STANDARD_OBJECTS.contains(name);
            if (candidate && !info.isCustomSetting() && info.isUpdateable() && info.isQueryable()) {
                options.add(new Option(info.getLabel() + ' (' + name + ')', name));
            }
        }
        options.sort(new ByLabel());
        return options;
    }

    /** Field names for a slot. A blank slot is the main photo. */
    public static String photoFieldFor(String slot) {
        return String.isBlank(slot) ? LVT_PhotoController.MAIN_PHOTO_FIELD : 'LVT_Photo_' + slot.trim() + '_Version_Id__c';
    }

    public static String thumbnailFieldFor(String slot) {
        return String.isBlank(slot) ? MAIN_THUMBNAIL_FIELD : 'LVT_Thumbnail_' + slot.trim() + '__c';
    }

    @AuraEnabled
    public static Status getStatus(String objectApiName, String slot) {
        Schema.SObjectType objectType = String.isBlank(objectApiName)
            ? null : Schema.getGlobalDescribe().get(objectApiName);
        if (objectType == null) {
            throw error('Object not found: ' + objectApiName);
        }
        if (String.isNotBlank(slot) && !SLOT_NAME.matcher(slot.trim()).matches()) {
            throw error('A photo name must start with a letter and use only letters and numbers (up to 19).');
        }
        Schema.DescribeSObjectResult info = objectType.getDescribe();
        Map<String, Schema.SObjectField> fields = info.fields.getMap();

        Status status = new Status();
        status.objectLabel = info.getLabel();
        status.objectApiName = info.getName();
        status.photoFieldApiName = photoFieldFor(slot);
        status.thumbnailFieldApiName = thumbnailFieldFor(slot);

        Schema.SObjectField photo = fields.get(status.photoFieldApiName);
        if (photo != null) {
            status.photoFieldExists = true;
            status.photoFieldValid = LVT_PhotoController.isSlotField(photo.getDescribe());
            if (!status.photoFieldValid) {
                status.photoFieldProblem = 'it must be a Text field with length 18 (not a formula).';
            }
        }

        Schema.SObjectField thumb = fields.get(status.thumbnailFieldApiName);
        if (thumb != null) {
            Schema.DescribeFieldResult t = thumb.getDescribe();
            status.thumbnailFieldExists = true;
            status.thumbnailFieldValid = t.isCalculated() && t.getType() == Schema.DisplayType.STRING;
            if (!status.thumbnailFieldValid) {
                status.thumbnailFieldProblem = 'it must be a Formula field with return type Text.';
            }
        }

        for (Schema.DescribeFieldResult f : LVT_PhotoController.slotFields(info)) {
            status.existingSlots.add(f.getLabel());
        }
        return status;
    }

    private static AuraHandledException error(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    private class ByLabel implements System.Comparator<Option> {
        public Integer compare(Option a, Option b) {
            return a.label.compareTo(b.label);
        }
    }
}
