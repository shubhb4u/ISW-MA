import { LightningElement, wire } from 'lwc';
import { CheckoutInformationAdapter } from "commerce/checkoutApi";
import createOpportunitiesAndQuotesFromCartData from '@salesforce/apex/ISW_CreateCPQData.createOpportunitiesAndQuotesFromCartData';
import sendPaymentRequest from '@salesforce/apex/ISW_StripePaymentHelper.sendPaymentRequest';
import getQuoteLineItems from '@salesforce/apex/ISW_StripePaymentHelper.getQuoteLineItems';

export default class ISW_QuoteSummary extends LightningElement {

    cartId;
    checkoutId;
    cartSummary;
    quoteData = null;
    isLoading = true;
    errorMessage = '';
    isPreview = false;
    isProcessing = false;

    @wire(CheckoutInformationAdapter, {})
    checkoutInfo({ error, data }) {
        this.isPreview = this.isInSitePreview(); 

        if (this.isPreview) {
            this.isLoading = false;
            return;
        }
        if (data) {
            console.log("Checkout Information: ", JSON.stringify(data));
            this.checkoutId = data.checkoutId;
            this.cartSummary = data.cartSummary;
            this.cartId = data.cartSummary?.cartId;
            if (this.cartId) {
                this.createQuote(this.cartId);
            }
        } else if (error) {
            console.error("Error fetching checkout information: ", JSON.stringify(error));
            this.errorMessage = 'Failed to load checkout information';
            this.isLoading = false;
        }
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

    get lineItemCount() {
        return this.quoteData?.quoteSummary?.lineItemCount;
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
                this.quoteData = result;
            } else {
                this.errorMessage = result.message || 'Failed to create quote';
            }
        } catch (error) {
            console.error('Error creating quote:', error);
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
                window.open(result.url);
            } else {
                throw new Error(result.message || 'Failed to create payment session');
            }
            
        } catch (error) {
            console.error('Error creating payment session:', error);
            this.errorMessage = error.body?.message || error.message || 'An error occurred';
            this.isProcessing = false;
        }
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