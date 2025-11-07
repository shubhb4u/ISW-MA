import { LightningElement, wire } from 'lwc';
import { CheckoutInformationAdapter } from "commerce/checkoutApi";
import createOpportunitiesAndQuotesFromCartData from '@salesforce/apex/ISW_CreateCPQData.createOpportunitiesAndQuotesFromCartData';
import checkQuoteLastCalculationCompleted from '@salesforce/apex/ISW_CreateCPQData.checkQuoteLastCalculationCompleted';
import checkQuoteTaxCalculationCompleted from '@salesforce/apex/ISW_CreateCPQData.checkQuoteTaxCalculationCompleted';
import updateTax from '@salesforce/apex/ISW_CreateCPQData.updateTax';
import sendPaymentRequest from '@salesforce/apex/ISW_StripePaymentHelper.sendPaymentRequest';
import getQuoteLineItems from '@salesforce/apex/ISW_StripePaymentHelper.getQuoteLineItems';
import { refreshCartSummary } from 'commerce/cartApi';
import { NavigationMixin } from 'lightning/navigation';
import getCartStatus from '@salesforce/apex/ISW_CreateCPQData.getCartStatus';


export default class ISW_QuoteSummary extends NavigationMixin(LightningElement) {

    cartId;
    checkoutId;
    quoteData = null;
    isLoading = true;
    errorMessage = '';
    isPreview = false;
    isProcessing = false;
    showWaitingForPayment = false;
    CurrencyIsoCode = '';

    pollingIntervalId;
    pollingTimeoutId;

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
            this.CurrencyIsoCode = data.cartSummary?.currencyIsoCode;
            if (this.cartId && data.checkoutStatus === 200) {
                this.createQuote(this.cartId);
            }
        } else if (error) {
            console.error("Error fetching checkout information: ", JSON.stringify(error));
            this.errorMessage = 'Failed to load checkout information';
            this.isLoading = false;
        }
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

    get isCheckoutDisabled() {
        return !this.hasQuote || this.isLoading;
    }

    async createQuote(cartId) {
        this.isLoading = true;
        this.errorMessage = '';

        try {
            const result = await createOpportunitiesAndQuotesFromCartData({ cartId: cartId });
            console.log('Quote Response:', JSON.stringify(result));

            if (result.success) {
                /*// Start polling after quote create success
                console.log('Start Quote Calculation Polling...');
                await this.pollCalculationStatus(result.quoteId);
                console.log('Start Tax Update...');
                const startTaxCalc = await updateTax({ quoteId: result.quoteId });

                if(startTaxCalc) {
                    console.log('Start Quote Tax Calculation Polling...');
                    await this.pollTaxCalculationStatus(result.quoteId);
                }*/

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

    pollCalculationInterval;

    pollCalculationStatus(quoteId) {
        return new Promise((resolve, reject) => {
            this.pollCalculationInterval = setInterval(async () => {
                try {
                    const isDone = await checkQuoteLastCalculationCompleted({ quoteId });

                    console.log('Quote Calculation Completed Check:', isDone);

                    if (isDone === true) {
                        console.log('Quote Calculation Completed Check:', isDone);
                        clearInterval(this.pollCalculationInterval);
                        resolve(true);
                    }
                } catch (error) {
                    console.error('Polling Error:', error);
                    clearInterval(this.pollCalculationInterval);
                    reject(error);
                }
            }, 3000); // Poll every 3 seconds
        });
    }

    pollTaXCalculationInterval;

    pollTaxCalculationStatus(quoteId) {
        return new Promise((resolve, reject) => {
            this.pollTaXCalculationInterval = setInterval(async () => {
                try {
                    const isDone = await checkQuoteTaxCalculationCompleted({ quoteId });

                    console.log('Tax Calculation Completed Check:', isDone);

                    if (isDone === true) {
                        console.log('Tax Calculation is Completed:', isDone);
                        clearInterval(this.pollTaXCalculationInterval);
                        resolve(true);
                    }
                } catch (error) {
                    console.error('Polling Error:', error);
                    clearInterval(this.pollTaXCalculationInterval);
                    reject(error);
                }
            }, 3000); // Poll every 3 seconds
        });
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

                // Open in new tab
                const stripeWindow = window.open(result.url, '_blank');

                // Check if popup was blocked
                if (!stripeWindow || stripeWindow.closed || typeof stripeWindow.closed == 'undefined') {
                    // Popup blocked - fallback to same tab
                    window.location.href = result.url;
                } else {
                    // Show waiting message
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

    // ✅ Start polling every 2 minutes
    startPolling() {
        console.log('Starting polling every 3 seconds');

        // Poll every 3 seconds
        this.pollingIntervalId = setInterval(() => {
            this.checkCartStatus();
        }, 3000); // 3 seconds

        // Timeout after 5 minutes
        this.pollingTimeoutId = setTimeout(() => {
            console.log('Timeout - redirecting home');
            this.stopPolling();
            this.navigateToHome();
        }, 300000); // 5 minutes
    }

    // ✅ Check cart status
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

    // Add this new method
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