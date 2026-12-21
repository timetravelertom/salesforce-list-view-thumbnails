@IsTest
private class LVT_Tests {

    private static final String MAIN_FIELD = 'LVT_Photo_Version_Id__c';
    private static final String BACK_FIELD = 'LVT_Photo_Back_Version_Id__c';

    // A 1x1 PNG
    private static final Blob PNG = EncodingUtil.base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

    private static final String TESTER_USERNAME = 'lvt-tester@example.com.' + UserInfo.getOrganizationId();

    // The photo fields are only readable and writable with List View Thumbnails' permission sets,
    // so the tests run as a user who has them, whoever runs the tests.
    @TestSetup
    static void makeTester() {
        User tester = new User(
            Alias = 'lvttest', Email = 'lvt-tester@example.com', LastName = 'LVT Tester',
            Username = TESTER_USERNAME, ProfileId = UserInfo.getProfileId(),
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York');
        insert tester;
        List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
        for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN ('LVT_Admin', 'LVT_User')]) {
            assignments.add(new PermissionSetAssignment(AssigneeId = tester.Id, PermissionSetId = ps.Id));
        }
        insert assignments;
    }

    private static User tester() {
        return [SELECT Id FROM User WHERE Username = :TESTER_USERNAME];
    }

    private static LVT_Demo_Item__c newItem(String name) {
        LVT_Demo_Item__c item = new LVT_Demo_Item__c(Name = name);
        insert item;
        return item;
    }

    private static ContentVersion attach(Id recordId, String fileName, Blob data) {
        ContentVersion cv = new ContentVersion(
            Title = fileName, PathOnClient = fileName, VersionData = data, FirstPublishLocationId = recordId);
        insert cv;
        return [SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id];
    }

    private static LVT_Demo_Item__c reload(Id itemId) {
        return [SELECT LVT_Photo_Version_Id__c, LVT_Photo_Back_Version_Id__c FROM LVT_Demo_Item__c WHERE Id = :itemId];
    }

    private static Map<String, String> photos(String field, Id versionId) {
        return new Map<String, String>{ field => versionId == null ? null : String.valueOf(versionId) };
    }

    // ---- getState ----

    @IsTest
    static void stateListsSlotsAndImageFiles() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Chair');
            ContentVersion image = attach(item.Id, 'chair.png', PNG);
            attach(item.Id, 'notes.txt', Blob.valueOf('not an image'));

            LVT_PhotoController.PhotoState state = LVT_PhotoController.getState(item.Id);

            Assert.isTrue(state.fieldReady);
            Assert.areEqual(2, state.slots.size(), 'Main and Back slots');
            Assert.areEqual(MAIN_FIELD, state.slots[0].fieldApiName, 'The main photo comes first');
            Assert.areEqual('Photo', state.slots[0].label);
            Assert.areEqual(BACK_FIELD, state.slots[1].fieldApiName);
            Assert.areEqual('Back Photo', state.slots[1].label);
            Assert.isTrue(state.slots[0].canEdit);
            Assert.isNull(state.slots[0].currentVersionId);
            Assert.areEqual(1, state.images.size(), 'Only the PNG should be offered');
            Assert.areEqual(image.Id, state.images[0].versionId);
        }
    }

    @IsTest
    static void stateOnObjectWithoutPhotoFields() {
        System.runAs(tester()) {
            Account acct = new Account(Name = 'No photos here');
            insert acct;
            Schema.DescribeSObjectResult info = Account.SObjectType.getDescribe();
            LVT_PhotoController.PhotoState state = LVT_PhotoController.getState(acct.Id);
            Assert.areEqual(info.getLabel(), state.objectLabel);
            // Only checkable where Account hasn't been set up with the utility.
            if (LVT_PhotoController.slotFields(info).isEmpty()) {
                Assert.isFalse(state.fieldReady);
                Assert.isTrue(state.slots.isEmpty());
            }
        }
    }

    @IsTest
    static void stateIgnoresJunkInTheField() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Lamp');
            item.LVT_Photo_Version_Id__c = 'not-an-id';
            update item;
            LVT_PhotoController.PhotoState state = LVT_PhotoController.getState(item.Id);
            Assert.areEqual('not-an-id', state.slots[0].currentVersionId);
            Assert.isNull(state.slots[0].currentDocumentId);
            Assert.areEqual('missing', state.slots[0].currentStatus);
        }
    }

    @IsTest
    static void stateReportsAttachedDeletedAndDetachedPhotos() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Bench');
            LVT_Demo_Item__c other = newItem('Elsewhere');
            ContentVersion attached = attach(item.Id, 'bench.png', PNG);
            ContentVersion deleted = attach(item.Id, 'bench-back.png', PNG);
            ContentVersion elsewhere = attach(other.Id, 'elsewhere.png', PNG);

            LVT_PhotoController.savePhotos(item.Id, photos(MAIN_FIELD, attached.Id));
            LVT_PhotoController.PhotoState state = LVT_PhotoController.getState(item.Id);
            Assert.areEqual('ok', state.slots[0].currentStatus);
            Assert.areEqual('none', state.slots[1].currentStatus, 'No Back photo yet');

            // Back photo's file gets deleted
            LVT_PhotoController.savePhotos(item.Id, photos(BACK_FIELD, deleted.Id));
            delete new ContentDocument(Id = deleted.ContentDocumentId);
            // Main photo points at a file that is only attached to another record
            item.LVT_Photo_Version_Id__c = String.valueOf(elsewhere.Id);
            update item;

            state = LVT_PhotoController.getState(item.Id);
            Assert.areEqual('detached', state.slots[0].currentStatus);
            Assert.areEqual(elsewhere.ContentDocumentId, state.slots[0].currentDocumentId);
            Assert.areEqual('missing', state.slots[1].currentStatus);
            Assert.isNull(state.slots[1].currentDocumentId);

            // Removing a photo whose file is gone still works
            LVT_PhotoController.savePhotos(item.Id, photos(BACK_FIELD, null));
            Assert.isNull(reload(item.Id).LVT_Photo_Back_Version_Id__c);
        }
    }

    // ---- savePhotos ----

    @IsTest
    static void setAndRemoveOnePhoto() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Desk');
            ContentVersion image = attach(item.Id, 'desk.jpg', PNG);

            Map<String, String> saved = LVT_PhotoController.savePhotos(item.Id, photos(MAIN_FIELD, image.Id));
            Assert.areEqual(String.valueOf(image.Id), saved.get(MAIN_FIELD));
            Assert.areEqual(String.valueOf(image.Id), reload(item.Id).LVT_Photo_Version_Id__c);
            Assert.isNull(reload(item.Id).LVT_Photo_Back_Version_Id__c, 'Other slots are untouched');

            LVT_PhotoController.PhotoState state = LVT_PhotoController.getState(item.Id);
            Assert.areEqual(image.ContentDocumentId, state.slots[0].currentDocumentId);

            LVT_PhotoController.savePhotos(item.Id, photos(MAIN_FIELD, null));
            Assert.isNull(reload(item.Id).LVT_Photo_Version_Id__c, 'Removing clears the field');
            Assert.areEqual(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :item.Id],
                'Removing the photo must not delete the file');
        }
    }

    @IsTest
    static void saveTwoSlotsAtOnce() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Cabinet');
            ContentVersion front = attach(item.Id, 'front.png', PNG);
            ContentVersion back = attach(item.Id, 'back.png', PNG);

            LVT_PhotoController.savePhotos(item.Id, new Map<String, String>{
                MAIN_FIELD => String.valueOf(front.Id), BACK_FIELD => String.valueOf(back.Id)
            });

            LVT_Demo_Item__c saved = reload(item.Id);
            Assert.areEqual(String.valueOf(front.Id), saved.LVT_Photo_Version_Id__c);
            Assert.areEqual(String.valueOf(back.Id), saved.LVT_Photo_Back_Version_Id__c);
            Assert.areEqual(new Map<String, String>(), LVT_PhotoController.savePhotos(item.Id, new Map<String, String>()),
                'Nothing to save is fine');
        }
    }

    @IsTest
    static void onlyPhotoFieldsCanBeWritten() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Original name');
            try {
                LVT_PhotoController.savePhotos(item.Id, new Map<String, String>{ 'Name' => 'Hacked' });
                Assert.fail('Expected an error');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not a photo field'), e.getMessage());
            }
            Assert.areEqual('Original name', [SELECT Name FROM LVT_Demo_Item__c WHERE Id = :item.Id].Name);
        }
    }

    @IsTest
    static void cannotUseAFileFromAnotherRecord() {
        System.runAs(tester()) {
            LVT_Demo_Item__c mine = newItem('Mine');
            LVT_Demo_Item__c other = newItem('Other');
            ContentVersion otherImage = attach(other.Id, 'other.png', PNG);
            try {
                LVT_PhotoController.savePhotos(mine.Id, photos(MAIN_FIELD, otherImage.Id));
                Assert.fail('Expected an error');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not attached'), e.getMessage());
            }
            Assert.isNull(reload(mine.Id).LVT_Photo_Version_Id__c);
        }
    }

    @IsTest
    static void cannotSavePhotoOnObjectWithoutPhotoFields() {
        System.runAs(tester()) {
            Account acct = new Account(Name = 'No photos here');
            insert acct;
            if (!LVT_PhotoController.slotFields(Account.SObjectType.getDescribe()).isEmpty()) {
                return; // Account has been set up in this org
            }
            try {
                LVT_PhotoController.savePhotos(acct.Id, new Map<String, String>{ MAIN_FIELD => null });
                Assert.fail('Expected an error');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not set up'), e.getMessage());
            }
        }
    }

    @IsTest
    static void missingOrInvalidFileIsReported() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Shelf');
            ContentVersion image = attach(item.Id, 'shelf.png', PNG);
            delete new ContentDocument(Id = image.ContentDocumentId);
            for (String value : new List<String>{ String.valueOf(image.Id), 'garbage' }) {
                try {
                    LVT_PhotoController.savePhotos(item.Id, new Map<String, String>{ MAIN_FIELD => value });
                    Assert.fail('Expected an error for ' + value);
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('not found'), e.getMessage());
                }
            }
        }
    }

    // ---- New versions follow ----

    @IsTest
    static void newVersionUpdatesEverySlotUsingTheFile() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Table');
            LVT_Demo_Item__c bystander = newItem('Bystander');
            ContentVersion v1 = attach(item.Id, 'table.png', PNG);
            ContentVersion backImage = attach(item.Id, 'table-back.png', PNG);
            ContentVersion otherImage = attach(bystander.Id, 'other.png', PNG);
            LVT_PhotoController.savePhotos(item.Id, new Map<String, String>{
                MAIN_FIELD => String.valueOf(v1.Id), BACK_FIELD => String.valueOf(backImage.Id)
            });
            LVT_PhotoController.savePhotos(bystander.Id, photos(MAIN_FIELD, otherImage.Id));

            Test.startTest();
            ContentVersion v2 = new ContentVersion(
                ContentDocumentId = v1.ContentDocumentId, Title = 'table v2', PathOnClient = 'table-v2.png', VersionData = PNG);
            insert v2;
            Test.stopTest();

            LVT_Demo_Item__c after = reload(item.Id);
            Assert.areEqual(String.valueOf(v2.Id), after.LVT_Photo_Version_Id__c, 'Main photo moves to the new version');
            Assert.areEqual(String.valueOf(backImage.Id), after.LVT_Photo_Back_Version_Id__c, 'Back photo is a different file');
            Assert.areEqual(String.valueOf(otherImage.Id), reload(bystander.Id).LVT_Photo_Version_Id__c, 'Other records are untouched');
        }
    }

    @IsTest
    static void newVersionUpdatesBackSlotToo() {
        System.runAs(tester()) {
            LVT_Demo_Item__c item = newItem('Rug');
            ContentVersion back = attach(item.Id, 'rug-back.png', PNG);
            LVT_PhotoController.savePhotos(item.Id, photos(BACK_FIELD, back.Id));

            ContentVersion v2 = new ContentVersion(
                ContentDocumentId = back.ContentDocumentId, Title = 'rug back v2', PathOnClient = 'rug-back-v2.png', VersionData = PNG);
            insert v2;

            Assert.areEqual(String.valueOf(v2.Id), reload(item.Id).LVT_Photo_Back_Version_Id__c);
            Assert.isNull(reload(item.Id).LVT_Photo_Version_Id__c);
        }
    }

    // ---- Setup page ----

    @IsTest
    static void setupListsTheDemoObject() {
        System.runAs(tester()) {
            Boolean found = false;
            for (LVT_SetupController.Option o : LVT_SetupController.getObjects()) {
                found = found || o.value == 'LVT_Demo_Item__c';
            }
            Assert.isTrue(found, 'The demo object should be offered');
        }
    }

    @IsTest
    static void setupStatusForSlots() {
        System.runAs(tester()) {
            LVT_SetupController.Status main = LVT_SetupController.getStatus('LVT_Demo_Item__c', '');
            Assert.areEqual(MAIN_FIELD, main.photoFieldApiName);
            Assert.areEqual('LVT_Thumbnail__c', main.thumbnailFieldApiName);
            Assert.isTrue(main.photoFieldValid);
            Assert.isTrue(main.thumbnailFieldValid);
            Assert.areEqual(2, main.existingSlots.size());

            LVT_SetupController.Status back = LVT_SetupController.getStatus('LVT_Demo_Item__c', 'Back');
            Assert.areEqual(BACK_FIELD, back.photoFieldApiName);
            Assert.isTrue(back.photoFieldValid);
            Assert.isTrue(back.thumbnailFieldValid);

            LVT_SetupController.Status label = LVT_SetupController.getStatus('LVT_Demo_Item__c', 'Label');
            Assert.isFalse(label.photoFieldExists, 'A slot that has not been created yet');
            Assert.isFalse(label.thumbnailFieldExists);
        }
    }

    @IsTest
    static void setupRejectsBadInput() {
        System.runAs(tester()) {
            for (List<String> bad : new List<List<String>>{
                new List<String>{ 'No_Such_Object__c', '' },
                new List<String>{ 'LVT_Demo_Item__c', 'Back side' },
                new List<String>{ 'LVT_Demo_Item__c', '1st' }
            }) {
                try {
                    LVT_SetupController.getStatus(bad[0], bad[1]);
                    Assert.fail('Expected an error for ' + bad);
                } catch (AuraHandledException e) {
                    Assert.isNotNull(e.getMessage());
                }
            }
        }
    }
}
