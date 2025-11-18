import { LightningElement, wire, track } from 'lwc';
import { CheckoutInformationAdapter } from "commerce/checkoutApi";
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import createOpportunitiesAndQuotesFromCartData from '@salesforce/apex/ISW_CreateCPQData.createOpportunitiesAndQuotesFromCartData';
import sendPaymentRequest from '@salesforce/apex/ISW_StripePaymentHelper.sendPaymentRequest';
import getQuoteLineItems from '@salesforce/apex/ISW_StripePaymentHelper.getQuoteLineItems';
import { refreshCartSummary } from 'commerce/cartApi';
import { NavigationMixin } from 'lightning/navigation';
import getCartStatus from '@salesforce/apex/ISW_CreateCPQData.getCartStatus';
import getBillToShipTo from '@salesforce/apex/ISW_CreateCPQData.getBillToShipTo';
import saveBillToShipTo from '@salesforce/apex/ISW_CreateCPQData.saveBillToShipTo';
import getCountryPicklist from '@salesforce/apex/ISW_CreateCPQData.getCountryPicklist';


export default class ISW_QuoteSummary extends NavigationMixin(LightningElement) {

    cartId;
    checkoutId;
    quoteData = null;
    isLoading = true;
    errorMessage = '';
    isPreview = false;
    isProcessing = false;
    showWaitingForPayment = false;
    isSavingAddress = false;
    showQuoteSummary = false;
    isAddressLocked = false; // ✅ NEW: Flag to lock address fields
    CurrencyIsoCode = '';
    accountId = '';
    billToShipToId = null;
    hasExistingAddress = false;
    pollingIntervalId;
    pollingTimeoutId;
    countryOptions = [];
    
    @track firstName = '';
    @track lastName = '';
    @track country = '';
    @track street1 = '';
    @track street2 = '';
    @track city = '';
    @track state = '';
    @track zipCode = '';


    @wire(CheckoutInformationAdapter, {})
    checkoutInfo({ error, data }) {
        this.isPreview = this.isInSitePreview();

        if (this.isPreview) {
            this.isLoading = false;
            return;
        }
        if (data) {
            console.log("Checkout Information: ", JSON.stringify(data));
            this.errorMessage = '';
            this.checkoutId = data.checkoutId;
            this.cartId = data.cartSummary?.cartId;
            this.accountId = data.cartSummary?.accountId;
            this.CurrencyIsoCode = data.cartSummary?.currencyIsoCode;
            
            if (this.accountId && this.cartId && data.checkoutStatus === 200) {
                this.loadExistingAddress();
            }
        } else if (error) {
            console.error("Error fetching checkout information: ", JSON.stringify(error));
            this.errorMessage = 'Failed to load checkout information';
            this.isLoading = false;
        }
    }

    connectedCallback() {
        console.log('Component connected');
        
        getCountryPicklist()
            .then((options) => {
                if (Array.isArray(options) && options.length) {
                    this.countryOptions = options.map(opt => ({
                        label: opt.label,
                        value: opt.value
                    }));
                    console.log('✅ Country picklist loaded:', this.countryOptions.length);
                }
            })
            .catch((error) => {
                console.error('❌ Error loading country picklist:', error);
            });
    }

    disconnectedCallback() {
        this.stopPolling();
    }

    get hasQuote() {
        return this.quoteData && this.quoteData.success;
    }

    get quoteId() {
        return this.quoteData?.quoteSummary?.quoteId;
    }

    get quoteName() {
        return this.quoteData?.quoteSummary?.quoteName;
    }

    get netAmount() {
        return this.quoteData?.quoteSummary?.netAmount?.toFixed(2);
    }

    get subtotal() {
        return this.quoteData?.quoteSummary?.subtotal?.toFixed(2);
    }

    get lineItemCount() {
        return this.quoteData?.quoteSummary?.lineItemCount;
    }

    get taxAmount() {
        return this.quoteData?.quoteSummary?.totalTaxAmount;
    }

    get isExistingQuote() {
        return this.quoteData?.isExistingOpportunity;
    }

    get isFreeTrialOrder() {
        return this.netAmount === '0.00';
    }

    get buttonLabel() {
        return this.isFreeTrialOrder ? 'Validate Card' : 'Proceed to Payment';
    }

    get addressButtonLabel() {
        return this.isSavingAddress ? 'Saving...' : 'Next';
    }

    get isCheckoutDisabled() {
        return !this.hasQuote || this.isLoading;
    }

    // ✅ NEW: Getter for showing edit button
    get showEditButton() {
        return this.isAddressLocked && !this.showQuoteSummary;
    }

    async loadExistingAddress() {
        this.isLoading = true;
        try {
            const result = await getBillToShipTo({ accountId: this.accountId });
            console.log('Bill To Ship To Response:', JSON.stringify(result));
            
            if (result && result.Id) {
                this.billToShipToId = result.Id;
                this.hasExistingAddress = true;
                
                const fullName = result.Attention_To__c || '';
                const nameParts = fullName.trim().split(' ');
                
                this.firstName = nameParts[0] || '';
                this.lastName = nameParts.slice(1).join(' ') || '';
                this.country = result.Country_Picklist__c || '';
                this.street1 = result.Street_1__c || '';
                this.street2 = result.Street_2__c || '';
                this.city = result.City__c || '';
                this.state = result.State__c || '';
                this.zipCode = result.Zip_Postal_Code__c || '';
                
                console.log('✅ Form auto-populated with existing address');
            } else {
                console.log('ℹ️ No existing address found - form will be empty');
                this.hasExistingAddress = false;
            }
        } catch (error) {
            console.error('❌ Error loading existing address:', error);
            this.hasExistingAddress = false;
        } finally {
            this.isLoading = false;
        }
    }

    handleFirstNameChange(event) {
        this.firstName = event.target.value;
    }

    handleLastNameChange(event) {
        this.lastName = event.target.value;
    }

    handleCountryChange(event) {
        this.country = event.detail.value;
        console.log('Country selected:', event.detail.value);
    }

    handleStreet1Change(event) {
        this.street1 = event.target.value;
    }

    handleStreet2Change(event) {
        this.street2 = event.target.value;
    }

    handleCityChange(event) {
        this.city = event.target.value;
    }

    handleStateChange(event) {
        this.state = event.target.value;
    }

    handleZipChange(event) {
        this.zipCode = event.target.value;
    }

    // ✅ NEW: Edit address handler
    handleEditAddress() {
        this.isAddressLocked = false;
        this.showQuoteSummary = false;
        this.quoteData = null;
        console.log('🔓 Address unlocked for editing');
    }

    async handleFormSubmit(event) {
        event.preventDefault();
        
        // Validate required fields
        if (!this.firstName || !this.lastName || 
            !this.country || !this.street1 ||
            !this.city || !this.state || 
            !this.zipCode) {
            
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error',
                    message: 'Please fill in all required fields',
                    variant: 'error'
                })
            );
            return;
        }
    
        this.isSavingAddress = true;
        this.errorMessage = '';
    
        try {
            const fullName = `${this.firstName} ${this.lastName}`.trim();
            
            const billToShipToData = {
                Account__c: this.accountId,
                Attention_To__c: fullName,
                Country_Picklist__c: this.country,
                Country__c: this.country,
                Street_1__c: this.street1,
                Street_2__c: this.street2,
                City__c: this.city,
                State__c: this.state,
                Zip_Postal_Code__c: this.zipCode
            };
            
            console.log('💾 Saving/Updating Bill To Ship To:', JSON.stringify(billToShipToData));
            
            const result = await saveBillToShipTo({ 
                billToShipToData: JSON.stringify(billToShipToData)
            });
    
            if (result && result.Id) {
                this.billToShipToId = result.Id;
                const wasExisting = this.hasExistingAddress;
                this.hasExistingAddress = true;
                
                const message = wasExisting ? 'Address updated successfully' : 'Address saved successfully';
                
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Success',
                        message: message,
                        variant: 'success'
                    })
                );
    
                // ✅ Lock the address fields
                this.isAddressLocked = true;
                
                // Show quote summary section
                this.showQuoteSummary = true;
                
                // Create/update the quote
                console.log('📊 Creating/updating quote...');
                if (this.cartId) {
                    this.isLoading = true;
                    await this.createQuote(this.cartId);
                }
            } else {
                throw new Error('Failed to save address');
            }
    
        } catch (error) {
            console.error('❌ Error saving address:', error);
            this.errorMessage = error.body?.message || error.message || 'Failed to save address';
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error',
                    message: this.errorMessage,
                    variant: 'error'
                })
            );
        } finally {
            this.isSavingAddress = false;
        }
    }

    async createQuote(cartId) {
        this.isLoading = true;
        this.errorMessage = '';

        try {
            const result = await createOpportunitiesAndQuotesFromCartData({ cartId: cartId });
            console.log('Quote Response:', JSON.stringify(result));

            if (result.success) {
                this.quoteData = result;
                this.errorMessage = '';
            } else {
                this.quoteData = null;
                this.errorMessage = result.message || 'Failed to create quote';
            }
        } catch (error) {
            console.error('Error creating quote:', error);
            this.quoteData = null;
            this.errorMessage = error.body?.message || error.message || 'An error occurred';
        } finally {
            this.isLoading = false;
        }
    }

    async handleCheckout() {
        if (this.isCheckoutDisabled) return;

        this.isProcessing = true;
        this.errorMessage = '';

        try {
            const quoteLines = await getQuoteLineItems({ quoteId: this.quoteId });

            if (!quoteLines || quoteLines.length === 0) {
                throw new Error('No items found in quote');
            }

            const result = await sendPaymentRequest({
                productsJson: JSON.stringify(quoteLines),
                quoteId: this.quoteId,
                cartId: this.cartId
            });

            if (result.success && result.url) {
                console.log('Checkout success:', JSON.stringify(result));

                const stripeWindow = window.open(result.url, '_blank');

                if (!stripeWindow || stripeWindow.closed || typeof stripeWindow.closed == 'undefined') {
                    window.location.href = result.url;
                } else {
                    this.showWaitingForPayment = true;
                    this.isProcessing = false;
                    this.startPolling();
                }
            } else {
                throw new Error(result.message || 'Failed to create payment session');
            }

        } catch (error) {
            console.error('Error creating payment session:', error);
            this.errorMessage = error.body?.message || error.message || 'An error occurred';
            this.isProcessing = false;
        }
    }

    startPolling() {
        console.log('Starting polling every 3 seconds');

        this.pollingIntervalId = setInterval(() => {
            this.checkCartStatus();
        }, 3000);

        this.pollingTimeoutId = setTimeout(() => {
            console.log('Timeout - redirecting home');
            this.stopPolling();
            this.navigateToHome();
        }, 300000);
    }

    async checkCartStatus() {
        console.log('Checking cart status...');

        try {
            const status = await getCartStatus({ cartId: this.cartId });
            console.log('Cart status:', status);

            if (status === 'Closed') {
                console.log('Cart closed - navigating home');
                this.stopPolling();

                await refreshCartSummary();
                this.navigateToHome();
            }
        } catch (error) {
            console.error('Error checking status:', error);
        }
    }

    stopPolling() {
        if (this.pollingIntervalId) {
            clearInterval(this.pollingIntervalId);
        }
        if (this.pollingTimeoutId) {
            clearTimeout(this.pollingTimeoutId);
        }
    }

    navigateToHome() {
        this[NavigationMixin.Navigate]({
            type: 'comm__namedPage',
            attributes: {
                name: 'Home'
            }
        });
    }

    isInSitePreview() {
        let url = document.URL;
        return (
            url.indexOf("sitepreview") > 0 ||
            url.indexOf("livepreview") > 0 ||
            url.indexOf("live-preview") > 0 ||
            url.indexOf("live.") > 0 ||
            url.indexOf(".builder.") > 0
        );
    }
}