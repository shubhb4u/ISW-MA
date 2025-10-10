import { LightningElement, api, track } from 'lwc';
import sendPaymentRequest from '@salesforce/apex/ISW_StripePaymentHelper.sendPaymentRequest';
import getQuoteLineItems from '@salesforce/apex/ISW_StripePaymentHelper.getQuoteLineItems';

export default class ISW_CheckoutButton extends LightningElement {
    @api quoteId = '';
    @api buttonText = 'Checkout';
    @api buttonVariant = 'primary'; 
    @api disabled = false;
    @api size = 'medium'; 
    
    @track isLoading = false;
    @track errorMessage = '';
    
    get buttonClasses() {
        let classes = 'checkout-button';
        classes += ` ${this.buttonVariant}`;
        classes += ` ${this.size}`;
        
        if (this.isLoading) classes += ' loading';
        if (this.isDisabled) classes += ' disabled';
        
        return classes;
    }
    
    get isDisabled() {
        return this.disabled || this.isLoading;
    }

    onChangeHandler(){
        this.quoteId = this.refs.quote?.value || '';
    }
    
    async handleCheckout() {
        
        if (this.isDisabled) return;
        
        this.isLoading = true;
        this.errorMessage = '';
        
        try {

            // Get quote line items
            const quoteLines = await getQuoteLineItems({ quoteId: this.quoteId });
            
            if (!quoteLines || quoteLines.length === 0) {
                throw new Error('No items found in quote');
            }
            
            // Send payment request
            const result = await sendPaymentRequest({
                productsJson: JSON.stringify(quoteLines),
                quoteId: this.quoteId
            });
            
            if (result.success && result.url) {
                // Dispatch success event to parent
                this.dispatchEvent(new CustomEvent('checkoutsuccess', {
                    detail: {
                        quoteId: this.quoteId,
                        paymentUrl: result.url,
                        paymentId: result.id,
                        totalAmount: result.totalAmount,
                        paymentType: result.paymentType
                    }
                }));
                
                // Redirect to payment
                window.open(result.url, '_blank');
                this.isLoading = false;
                
            } else {
                throw new Error('Failed to create payment session');
            }
            
        } catch (error) {
            this.handleError(error);
        }
    }
    
    handleError(error) {
        this.isLoading = false;
        
        const errorMsg = error.body?.message || error.message || 'An unexpected error occurred';
        this.errorMessage = errorMsg;
        
        // Dispatch error event to parent
        this.dispatchEvent(new CustomEvent('checkouterror', {
            detail: {
                quoteId: this.quoteId,
                error: errorMsg
            }
        }));
    }
    
    // Public API methods
    @api
    reset() {
        this.isLoading = false;
        this.errorMessage = '';
    }
    
    @api
    setLoading(loading) {
        this.isLoading = loading;
    }
}