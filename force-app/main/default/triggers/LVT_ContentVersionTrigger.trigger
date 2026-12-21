// List View Thumbnails: keep record photos on the newest version of their file.
trigger LVT_ContentVersionTrigger on ContentVersion (after insert) {
    LVT_VersionHandler.handleNewVersions(Trigger.new);
}
