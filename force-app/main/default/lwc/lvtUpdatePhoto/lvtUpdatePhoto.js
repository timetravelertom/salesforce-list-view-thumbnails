import { LightningElement, api } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getState from '@salesforce/apex/LVT_PhotoController.getState';
import savePhotos from '@salesforce/apex/LVT_PhotoController.savePhotos';

const THUMBNAIL_URL = '/sfc/servlet.shepherd/version/renditionDownload?rendition=THUMB240BY180&versionId=';
// The original file. Salesforce creates the small preview a few seconds after an upload, so a new
// image falls back to the original until its preview exists.
const FULL_URL = '/sfc/servlet.shepherd/version/download/';

// Salesforce Ids are compared on their first 15 characters, since the fields may hold either form.
const sameId = (a, b) => Boolean(a && b && a.substring(0, 15) === b.substring(0, 15));

const PROBLEMS = {
    missing: 'This photo\'s file is no longer available. Choose another photo or remove it.',
    detached: 'This photo\'s file is no longer attached to this record. Choose another photo or remove it.'
};

export default class LvtUpdatePhoto extends LightningElement {
    acceptedFormats = ['.jpg', '.jpeg', '.png', '.gif', '.webp'];
    state;
    loading = true;
    saving = false;
    activeField;       // API name of the slot being edited
    selections = {};   // slot field API name -> chosen version Id, or null for "no photo"
    usingFull = {};    // version Id -> true when its preview failed and the original is shown instead
    broken = {};       // version Id -> true when neither the preview nor the original would load
    _recordId;

    // Quick actions receive recordId after the component is created, so load when it arrives.
    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        const changed = value !== this._recordId;
        this._recordId = value;
        if (value && changed) {
            this.load();
        }
    }

    async load(uploadedVersionId) {
        this.loading = true;
        try {
            const keepSelections = this.state ? { ...this.selections } : null;
            this.state = await getState({ recordId: this._recordId });
            const selections = {};
            for (const slot of this.slots) {
                selections[slot.fieldApiName] = keepSelections && slot.fieldApiName in keepSelections
                    ? keepSelections[slot.fieldApiName]
                    : slot.currentVersionId || null;
            }
            if (!this.activeField || !this.slots.some((s) => s.fieldApiName === this.activeField)) {
                const firstEditable = this.slots.find((s) => s.canEdit);
                this.activeField = (firstEditable || this.slots[0] || {}).fieldApiName;
            }
            if (uploadedVersionId !== undefined && this.activeSlot && this.activeSlot.canEdit) {
                // A new upload becomes the photo for the slot being edited.
                selections[this.activeField] = uploadedVersionId || (this.images[0] && this.images[0].versionId) || null;
            }
            this.selections = selections;
        } catch (error) {
            this.toast('error', 'Could not load photos', this.message(error));
        } finally {
            this.loading = false;
        }
    }

    // ---- State ----

    get slots() {
        return (this.state && this.state.slots) || [];
    }
    get activeSlot() {
        return this.slots.find((s) => s.fieldApiName === this.activeField);
    }
    get selection() {
        return this.selections[this.activeField] || null;
    }
    get objectLabel() {
        return this.state ? this.state.objectLabel : 'this object';
    }
    get notReady() {
        return Boolean(this.state && !this.state.fieldReady);
    }
    get hasSeveralSlots() {
        return this.slots.length > 1;
    }
    get canEdit() {
        return Boolean(this.activeSlot && this.activeSlot.canEdit);
    }
    get readOnly() {
        return Boolean(this.activeSlot && !this.activeSlot.canEdit);
    }
    get anyEditable() {
        return this.slots.some((s) => s.canEdit);
    }
    get images() {
        return (this.state && this.state.images) || [];
    }
    get hasImages() {
        return this.images.length > 0;
    }

    isChanged(slot) {
        const current = slot.currentVersionId || null;
        const chosen = this.selections[slot.fieldApiName] || null;
        if (!current && !chosen) {
            return false;
        }
        return !sameId(current, chosen);
    }
    get changedSlots() {
        return this.slots.filter((s) => s.canEdit && this.isChanged(s));
    }

    // ---- View ----

    get slotTabs() {
        return this.slots.map((slot) => {
            const selected = slot.fieldApiName === this.activeField;
            return {
                fieldApiName: slot.fieldApiName,
                label: slot.label,
                selected: String(selected),
                changed: this.isChanged(slot),
                needsAttention: Boolean(PROBLEMS[slot.currentStatus]),
                cssClass: selected ? 'lvt-slot lvt-slot-active' : 'lvt-slot'
            };
        });
    }

    get imageTiles() {
        return this.images.map((img) => {
            const selected = sameId(img.versionId, this.selection);
            // Show which other photos already use this image, so people don't pick it twice by mistake.
            const usedBy = this.hasSeveralSlots
                ? this.slots
                    .filter((s) => s.fieldApiName !== this.activeField)
                    .filter((s) => {
                        const chosen = this.selections[s.fieldApiName];
                        return sameId(chosen, img.versionId) ||
                            (sameId(chosen, s.currentVersionId) && s.currentDocumentId === img.documentId);
                    })
                    .map((s) => s.label)
                    .join(', ')
                : '';
            return {
                ...img,
                url: this.imageUrl(img.versionId),
                broken: Boolean(this.broken[img.versionId]),
                pressed: String(selected),
                usedBy: usedBy ? 'Used for ' + usedBy : '',
                cssClass: selected ? 'lvt-tile lvt-selected' : 'lvt-tile'
            };
        });
    }

    get previewUrl() {
        return this.selection ? this.imageUrl(this.selection) : null;
    }
    // A message when the saved photo's file was deleted or removed from the record, as long as
    // the user hasn't already chosen something else for this photo.
    get problem() {
        const slot = this.activeSlot;
        if (!slot || !this.selection || !sameId(this.selection, slot.currentVersionId)) {
            return '';
        }
        return PROBLEMS[slot.currentStatus] || '';
    }

    get previewBroken() {
        return Boolean(this.selection && this.broken[this.selection]);
    }

    imageUrl(versionId) {
        return (this.usingFull[versionId] ? FULL_URL : THUMBNAIL_URL) + versionId;
    }

    // First failure: the preview probably isn't ready yet, so show the original file.
    // Second failure: show "Preview not ready yet" instead of a broken image.
    handleImageError(event) {
        const id = event.currentTarget.dataset.id;
        if (!id) {
            return;
        }
        if (!this.usingFull[id]) {
            this.usingFull = { ...this.usingFull, [id]: true };
        } else {
            this.broken = { ...this.broken, [id]: true };
        }
    }

    get previewLabel() {
        const slot = this.activeSlot;
        const name = slot ? slot.label : 'Photo';
        if (this.problem) {
            return name + ': file not available';
        }
        if (!this.selection) {
            return slot && slot.currentVersionId ? name + ' will be removed' : name + ': none selected';
        }
        const img = this.images.find((i) => sameId(i.versionId, this.selection)) ||
            this.images.find((i) => slot && i.documentId === slot.currentDocumentId && sameId(this.selection, slot.currentVersionId));
        const title = img ? ': ' + img.title : '';
        return (slot && this.isChanged(slot) ? 'New ' + name.toLowerCase() : name) + title;
    }

    get canRemove() {
        return this.canEdit && Boolean(this.selection);
    }
    get saveDisabled() {
        return this.changedSlots.length === 0 || this.saving;
    }

    // ---- Actions ----

    handleSlot(event) {
        this.activeField = event.currentTarget.dataset.field;
    }

    handlePick(event) {
        this.selections = { ...this.selections, [this.activeField]: event.currentTarget.dataset.id };
    }

    async handleUpload(event) {
        const files = (event.detail && event.detail.files) || [];
        const uploaded = files.length ? files[0].contentVersionId : null;
        await this.load(uploaded || null);
    }

    handleRemove() {
        this.selections = { ...this.selections, [this.activeField]: null };
    }

    async handleSave() {
        const changed = this.changedSlots;
        const photos = {};
        for (const slot of changed) {
            photos[slot.fieldApiName] = this.selections[slot.fieldApiName] || null;
        }
        this.saving = true;
        try {
            await savePhotos({ recordId: this._recordId, photos });
            await notifyRecordUpdateAvailable([{ recordId: this._recordId }]);
            const title = changed.length > 1 ? 'Photos updated' : changed[0].label + ' updated';
            this.toast('success', title, '');
            this.close();
        } catch (error) {
            this.toast('error', 'Could not save', this.message(error));
        } finally {
            this.saving = false;
        }
    }

    close() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    toast(variant, title, message) {
        this.dispatchEvent(new ShowToastEvent({ variant, title, message }));
    }

    message(error) {
        return (error && error.body && error.body.message) || (error && error.message) || 'Unknown error';
    }
}
