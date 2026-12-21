# List View Thumbnails for Salesforce

Show a photo of each record in Salesforce list views, and let users choose or change it with an
**Update Photo** button. Built for things like physical inventory, where people need to see the item.

Salesforce Files can't be shown in list views on their own. This utility stores which image file is a
record's photo and turns it into a thumbnail with a formula field, so it works in list views, on record
pages, in reports and in the mobile app.

It includes:

- **Update Photo button** (a Lightning Web Component quick action): choose one of the record's image files,
  upload a new one (on mobile, straight from the camera), or remove the photo. Records can have several
  photos (for example, front and back), and the one button handles all of them.
- **List View Thumbnails Builder tab:** pick an object and follow the steps. It generates the thumbnail formula
  for you and checks that the fields are set up correctly.
- **Thumbnail Demo Item:** a small demo object that's already set up with two photos (main and Back), so you
  can try it before enabling your own objects. The Apex tests use it too, so keep it installed.

## Install

**As an unmanaged package** (version 1.0): open the link for your org type while logged in, then choose who to install it for.

- [**Install in production or a Developer Edition org**](https://login.salesforce.com/packaging/installPackage.apexp?p0=04tgL000000qG8j)
- [**Install in a sandbox**](https://test.salesforce.com/packaging/installPackage.apexp?p0=04tgL000000qG8j)

**Or with the Salesforce CLI**, from a clone of this repository:

```
sf project deploy start --source-dir force-app --target-org YOUR_ORG_ALIAS --test-level RunSpecifiedTests --tests LVT_Tests
```

### After installing

1. Assign **List View Thumbnails Admin** to yourself (builder tab and demo object).
2. Assign **List View Thumbnails User** to everyone who will use the Update Photo button.
3. Try it: open the **Thumbnail Demo Items** tab, create an item, click **Update Photo** and upload an image.
4. Open the **List View Thumbnails Builder** tab to enable your own objects.

> **Don't delete the Thumbnail Demo Item object.** The utility's Apex tests depend on it. Without it, the tests
> fail, which lowers your org's test coverage and can block your own deployments to production. Its tab is visible
> only to people with List View Thumbnails Admin, so regular users won't see it.

## Enabling an object

The builder tab walks you through these steps. For each object:

1. **A Text(18) field named `LVT_Photo_Version_Id`** (label "Photo Version Id"). It stores which file is the photo.
   The name must be exact, because that's how the Update Photo button finds it.
2. **A Formula (Text) field named `LVT_Thumbnail`** (label "Thumbnail"). The builder tab generates the formula,
   with a choice of size and image style.
3. **A quick action**: New Action → Lightning Web Component → `c:lvtUpdatePhoto`, labeled "Update Photo".
4. **Placement**: add the action to the page layout (or Dynamic Actions), and add Thumbnail to list views.

### More than one photo per record

Each extra photo is another pair of fields with a short name in them, such as `Back`:

| Photo | Photo field | Thumbnail field |
|---|---|---|
| Main | `LVT_Photo_Version_Id__c` | `LVT_Thumbnail__c` |
| Back | `LVT_Photo_Back_Version_Id__c` | `LVT_Thumbnail_Back__c` |
| Label | `LVT_Photo_Label_Version_Id__c` | `LVT_Thumbnail_Label__c` |

In the builder tab, type the name in **Photo name** and it gives you the exact field names, labels and formula.
Names start with a letter and use only letters and numbers (up to 19 characters).

The Update Photo button finds every photo field on the object by its name, so one button handles them all:
it shows a tab for each photo, labeled with the field's label ("Back Photo Version Id" shows as "Back Photo").
Changes to several photos are saved together. You don't need a second button. The main photo is optional:
an object can use only named photos.

Users who update photos need edit access to the Photo Version Id field. Anyone who sees the Thumbnail
field needs read access to both fields.

## How it works

- **The photo is always chosen on purpose.** Users pick one of the image files attached to the record, or
  upload a new one, with the Update Photo button. Other files attached to a record never become its photo
  by themselves.
- **New versions update the photo.** If someone uploads a new version of the file that is a record's photo
  (Upload New Version on the file), the photo switches to the new version automatically.
  - This runs in the background and also applies when the person uploading can edit the file but not the
    record. The reasoning: whoever is allowed to replace the file is replacing the photo. Only the photo
    field changes, and only when it pointed at an older version of that same file.
- **Several photos can use the same file.** The window shows which other photo already uses an image.
  A new version of that file updates every photo that uses it.
- **Removing the photo doesn't delete anything.** The file stays in the record's Files.
- **Deleting a photo's file, or removing it from the record, doesn't clear the photo automatically.** The
  thumbnail shows as a broken image until someone opens Update Photo, which explains that the file is no
  longer available (or no longer attached to this record) and offers to choose another photo or remove it.
  This is deliberate, to keep the utility light: it adds no trigger on file deletion.
- **Only files attached to the record can be chosen.** The button only offers, and the server only accepts,
  images attached to that record that the user can see.
- **Thumbnails can take a few seconds.** Salesforce creates the small preview image shortly after an upload.
  The Update Photo window shows a new upload right away (using the original file until the preview exists), but
  the Thumbnail field on the record and in list views may briefly show a broken image. Refreshing after a moment fixes it.
- **Supported images:** JPG, PNG, GIF and WebP.
- **Lightning and mobile only for changing photos.** The Update Photo button is a Lightning Web Component
  quick action, so it works in Lightning Experience and the Salesforce mobile app, not in Salesforce Classic.
  Thumbnails themselves are formula fields, so Classic users still see them in list views, pages and reports.
  The builder tab is Lightning only.

## Thumbnail or full image

The builder tab offers two image styles and two sizes:

- **Thumbnail** (recommended) uses Salesforce's built-in preview of the image
  (`/sfc/servlet.shepherd/version/renditionDownload?rendition=THUMB120BY90&versionId=...`, or `THUMB240BY180`
  for the large size). Previews keep the photo's shape within the size, and list views stay fast.
- **Full image** uses the original file (`/sfc/servlet.shepherd/version/download/...`). Formula `IMAGE()` needs
  both a height and a width for it, so it's fitted into a fixed 4:3 box: tall or square photos look stretched,
  and every row downloads the full photo. Use it only if previews don't display in your org.

## Files

| Path | What it is |
|---|---|
| `lwc/lvtUpdatePhoto` | The Update Photo quick action |
| `lwc/lvtSetup` | The builder tab |
| `classes/LVT_PhotoController.cls` | Loads and saves photos, with access checks |
| `classes/LVT_VersionHandler.cls`, `triggers/LVT_ContentVersionTrigger.trigger` | Keeps photos on the newest file version |
| `classes/LVT_SetupController.cls` | Object list and field checks for the builder tab |
| `classes/LVT_Tests.cls` | Tests |
| `objects/LVT_Demo_Item__c` | Demo object (also used by the tests) |
| `permissionsets/` | List View Thumbnails Admin and List View Thumbnails User |
