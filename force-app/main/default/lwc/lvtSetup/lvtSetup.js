import { LightningElement, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getObjects from '@salesforce/apex/LVT_SetupController.getObjects';
import getStatus from '@salesforce/apex/LVT_SetupController.getStatus';

// IMAGE() takes 2 parameters (natural size) or 4 (height and width); there's no height-only form.
// Thumbnails use Salesforce's previews, which keep each photo's shape within these sizes,
// so they're shown at natural size. Full images need an explicit box.
const SIZES = {
    small: { rendition: 'THUMB120BY90', height: 90, width: 120 },
    large: { rendition: 'THUMB240BY180', height: 180, width: 240 }
};
const RENDITION_BASE = '/sfc/servlet.shepherd/version/renditionDownload?rendition=';
const FULL_BASE = '/sfc/servlet.shepherd/version/download/';

export default class LvtSetup extends LightningElement {
    objectOptions = [];
    objectApiName = '';
    slot = '';
    size = 'small';
    quality = 'thumbnail';
    status;
    statusLoading = false;
    copyLabel = 'Copy formula';

    sizeOptions = [
        { label: 'Small (up to 120 × 90)', value: 'small' },
        { label: 'Large (up to 240 × 180)', value: 'large' }
    ];
    qualityOptions = [
        { label: 'Thumbnail', value: 'thumbnail' },
        { label: 'Full image', value: 'full' }
    ];

    @wire(getObjects)
    wiredObjects({ data, error }) {
        if (data) {
            this.objectOptions = data;
        } else if (error) {
            this.toast('error', 'Could not load objects', this.message(error));
        }
    }

    get objectLabel() {
        const option = this.objectOptions.find((o) => o.value === this.objectApiName);
        return option ? option.label.replace(/ \([^)]*\)$/, '') : this.objectApiName;
    }

    get statusTitle() {
        return 'Status for ' + this.objectLabel + (this.cleanSlot ? ' (' + this.cleanSlot + ' photo)' : '');
    }

    // Slot name, only when valid (letters and digits, starting with a letter)
    get cleanSlot() {
        const s = (this.slot || '').trim();
        return /^[A-Za-z][A-Za-z0-9]{0,18}$/.test(s) ? s : '';
    }
    get photoFieldName() {
        return this.cleanSlot ? 'LVT_Photo_' + this.cleanSlot + '_Version_Id' : 'LVT_Photo_Version_Id';
    }
    get photoFieldLabel() {
        return this.cleanSlot ? this.cleanSlot + ' Photo Version Id' : 'Photo Version Id';
    }
    get thumbFieldName() {
        return this.cleanSlot ? 'LVT_Thumbnail_' + this.cleanSlot : 'LVT_Thumbnail';
    }
    get thumbFieldLabel() {
        return this.cleanSlot ? this.cleanSlot + ' Thumbnail' : 'Thumbnail';
    }
    // Object Manager accepts the object's API name in its URLs, for standard and custom objects.
    get fieldsUrl() {
        return '/lightning/setup/ObjectManager/' + encodeURIComponent(this.objectApiName) + '/FieldsAndRelationships/view';
    }
    get actionsUrl() {
        return '/lightning/setup/ObjectManager/' + encodeURIComponent(this.objectApiName) + '/ButtonsLinksActions/view';
    }

    get step2Title() {
        return '2. Create the ' + this.photoFieldLabel + ' field';
    }
    get step3Title() {
        return '3. Create the ' + this.thumbFieldLabel + ' field';
    }
    get existingSlotsText() {
        const slots = this.status && this.status.existingSlots;
        if (!slots || !slots.length) {
            return '';
        }
        return 'Photo fields already on ' + this.objectLabel + ': ' + slots.join(', ') + '.';
    }

    get qualityHint() {
        return this.quality === 'thumbnail'
            ? 'Thumbnail loads Salesforce\'s small preview of each image, which keeps the photo\'s shape, so list views stay fast. Recommended.'
            : 'Full image loads the original file and fits it into a fixed 4:3 box: slower in long list views, and tall or square photos look stretched.';
    }

    get formula() {
        const size = SIZES[this.size];
        const field = this.photoFieldName + '__c';
        const alt = '"' + (this.cleanSlot ? this.cleanSlot + ' photo' : 'Photo') + '"';
        const image = this.quality === 'thumbnail'
            ? [
                '  IMAGE(',
                '    "' + RENDITION_BASE + size.rendition + '&versionId=" & ' + field + ',',
                '    ' + alt,
                '  )'
            ]
            : [
                '  IMAGE(',
                '    "' + FULL_BASE + '" & ' + field + ',',
                '    ' + alt + ',',
                '    ' + size.height + ', ' + size.width,
                '  )'
            ];
        return ['IF(', '  ISBLANK(' + field + '),', '  "",', ...image, ')'].join('\n');
    }

    get statusRows() {
        const s = this.status;
        if (!s) {
            return [];
        }
        return [
            this.row('photo', this.photoFieldLabel + ' field:', s.photoFieldExists, s.photoFieldValid, s.photoFieldProblem),
            this.row('thumb', this.thumbFieldLabel + ' field:', s.thumbnailFieldExists, s.thumbnailFieldValid, s.thumbnailFieldProblem)
        ];
    }

    row(key, label, exists, valid, problem) {
        if (exists && valid) {
            return { key, label, text: 'found and set up correctly.', icon: 'utility:success', variant: 'success', iconText: 'Done' };
        }
        if (exists) {
            return { key, label, text: 'found, but ' + (problem || 'it is not set up correctly.'), icon: 'utility:warning', variant: 'warning', iconText: 'Problem' };
        }
        return { key, label, text: 'not created yet.', icon: 'utility:clock', variant: undefined, iconText: 'To do' };
    }

    handleObject(event) {
        this.objectApiName = event.detail.value;
        this.refreshStatus();
    }

    handleSlotName(event) {
        this.slot = event.detail.value;
        // Check the status for the new name once typing pauses.
        clearTimeout(this.slotTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.slotTimer = setTimeout(() => this.refreshStatus(), 400);
    }

    handleSize(event) {
        this.size = event.detail.value;
    }

    handleQuality(event) {
        this.quality = event.detail.value;
    }

    async refreshStatus() {
        if (!this.objectApiName) {
            return;
        }
        this.statusLoading = true;
        try {
            this.status = await getStatus({ objectApiName: this.objectApiName, slot: this.cleanSlot });
        } catch (error) {
            this.status = null;
            this.toast('error', 'Could not check ' + this.objectApiName, this.message(error));
        } finally {
            this.statusLoading = false;
        }
    }

    async copyFormula() {
        const text = this.formula;
        let copied = false;
        try {
            await navigator.clipboard.writeText(text);
            copied = true;
        } catch (e) {
            // Clipboard access can be blocked inside Lightning; fall back to selecting the text.
            const box = this.template.querySelector('[data-copy="formula"]');
            if (box) {
                const range = document.createRange();
                range.selectNodeContents(box);
                const selection = window.getSelection();
                selection.removeAllRanges();
                selection.addRange(range);
                try {
                    copied = document.execCommand('copy');
                } catch (ignored) {
                    copied = false;
                }
            }
        }
        this.copyLabel = copied ? 'Copied' : 'Press Ctrl+C';
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            this.copyLabel = 'Copy formula';
        }, 2000);
    }

    toast(variant, title, message) {
        this.dispatchEvent(new ShowToastEvent({ variant, title, message }));
    }

    message(error) {
        return (error && error.body && error.body.message) || (error && error.message) || 'Unknown error';
    }
}
