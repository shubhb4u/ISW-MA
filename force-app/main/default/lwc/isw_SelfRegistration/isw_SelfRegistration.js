import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import basePath from '@salesforce/community/basePath';
import pageUrl from '@salesforce/resourceUrl/reCaptchav2';
import registerUser from '@salesforce/apex/ISW_SelfRegistrationProcess.registerUser';
import verifyRecaptcha from '@salesforce/apex/ISW_SelfRegistrationProcess.verifyRecaptcha';

const SITE_KEY = '6LdGFOErAAAAANFGhT8UbbUtLdbKDiuKlDJ5c7Y8';
const RECAPTCHA_URL = `https://www.google.com/recaptcha/enterprise.js?render=${SITE_KEY}`;

export default class Isw_SelfRegistration extends LightningElement {


    formData = {
        firstName: '',
        lastName: '',
        email: '',
        companyName: '',
    };

    navigateTo;
    captchaToken;
    captchaTokenVerified = false;

    get isSignupDisabled() {
        return !this.captchaTokenVerified;
    }

    constructor() {
        super();
        this.navigateTo = pageUrl;
        window.addEventListener("message", this.listenForMessage.bind(this));
    }

    captchaLoaded(event) {
        if (event.target.getAttribute('src') == pageUrl) {
            console.log('Google reCAPTCHA is loaded.');
        }
    }

    listenForMessage(event) {
        const data = event.data;
        console.log('📩 Message received from iframe:', data);

        if (data?.status === 'success') {
            this.captchaToken = data.token;
            verifyRecaptcha({ token: this.captchaToken })
                .then(result => {
                    if (result.success) {
                        console.log('✅ reCAPTCHA verified');
                        this.captchaTokenVerified = true;  // ✅ button will now re-render
                    } else {
                        this.captchaTokenVerified = false;
                        this.showToast('Error', 'reCAPTCHA verification failed.', 'error');
                    }
                })
                .catch(() => {
                    this.captchaTokenVerified = false;
                });
        } else if (data?.status === 'expired') {
            console.warn('⚠️ Captcha expired, disabling button');
            this.captchaToken = null;
            this.captchaTokenVerified = false;
        }
    }

    handleInputChange(event) {
        const fieldName = event.target.name;
        this.formData[fieldName] = event.target.value;
    }

     async handleSubmit(event) {
        event.preventDefault();
        console.log('Submit Clicked'); // ✅ Check if handler runs
        console.log('Form Data Before Submit: ', JSON.stringify(this.formData));

        if (!this.formData.lastName || !this.formData.email) {
            this.showToast('Error', 'Please fill in all required fields.', 'error');
            return;
        }

        // 1️⃣ Preserve guest cart before the user becomes authenticated
        await this.preserveGuestCart();

        registerUser({ data: this.formData })
            .then((result) => {
                console.log('User data: ', result);
                this.showToast('Success', 'Registration submitted successfully!', 'success');
                this.clearForm();
                this.captchaTokenVerified = false;
            })
            .catch(error => {
                console.error(error);
                this.showToast('Error', error.body?.message || 'Something went wrong', 'error');
            });
    }

    clearForm() {
        this.formData = {
            firstName: '',
            lastName: '',
            email: '',
            companyName: ''
        };
    }

    navigateToLogin() {
        window.location.href = `${basePath}/login`;
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message,
                variant
            })
        );
    }
}