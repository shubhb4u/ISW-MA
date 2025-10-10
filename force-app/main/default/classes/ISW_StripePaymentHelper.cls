public without sharing class ISW_StripePaymentHelper {
    
    // Configuration
    private static final String STRIPE_CREDENTIAL_NAME = 'Stripe_Credential';
    private static final Integer CENTS_MULTIPLIER = 100;
    private static final String SUBSCRIPTION_INTERVAL = 'month';
    
    // Static configuration
    public static String baseURL;
    public static String secretKey;
    public static String publicKey;
    
    static {
        // Stripe_Credential__mdt credentials = [
        //     SELECT Client_Id__c, Client_Secret__c, Base_Url__c 
        //     FROM Stripe_Credential__mdt 
        //     WHERE DeveloperName = :STRIPE_CREDENTIAL_NAME 
        //     LIMIT 1
        // ];
        // secretKey = credentials.Client_Secret__c;
        // publicKey = credentials.Client_Id__c;
        // baseURL = credentials.Base_Url__c;

        secretKey = 'sk_test_51S8oRrENyT9uFAC843LRosAOah9Vib9kFGBkUvynSrEir0kb9I1GMZvrUVODNW4lavKRmzRZfcjc8jEKdO6n3Fgb00JzzZkOXS';
        publicKey = 'pk_test_51S8oRrENyT9uFAC8IKN0BeMuesgIrKVnHAhSUfSBc1V9Gsczh1AkPUL1Fw9SPWbaawctybfhvc9txAIzQhbQGU5f00REeBvZDw';
        baseURL = 'https://api.stripe.com';
    
    }
    
    @AuraEnabled(cacheable=true)
    public static List<SBQQ__QuoteLine__c> getQuoteLineItems(String quoteId) {
        try {
            return [
                SELECT Id, Name, SBQQ__Product__c, SBQQ__Product__r.Name, 
                       SBQQ__Product__r.SBQQ__SubscriptionType__c, 
                       SBQQ__Product__r.SBQQ__SubscriptionPricing__c,
                       CurrencyIsoCode, SBQQ__Product__r.ProductCode, 
                       SBQQ__ListPrice__c, SBQQ__Quantity__c, SBQQ__NetTotal__c
                FROM SBQQ__QuoteLine__c
                WHERE SBQQ__Quote__c = :quoteId
            ];
        } catch (Exception e) {
            throw new AuraHandledException('Error fetching quote line items: ' + e.getMessage());
        }
    }
    
    /**
     * @description Main payment processing method - SIMPLIFIED for single price approach
     * Returns Map<String, Object> to match expected format { url: String, id: String }
     * @param productsJson JSON string of products
     * @param quoteId Quote identifier
     * @return Map containing payment URL and ID
     */
    @AuraEnabled
    public static Map<String, Object> sendPaymentRequest(String productsJson, String quoteId, String cartId) {
        Map<String, Object> result = new Map<String, Object>();
        
        try {
            // Validate inputs
            if (String.isBlank(productsJson)) {
                throw new AuraHandledException('Products cannot be empty');
            }
            if (String.isBlank(quoteId)) {
                throw new AuraHandledException('Quote ID is required');
            }
            
            // Parse products and calculate total
            List<SBQQ__QuoteLine__c> productList = (List<SBQQ__QuoteLine__c>) JSON.deserialize(productsJson, List<SBQQ__QuoteLine__c>.class);
            
            if (productList.isEmpty()) {
                throw new AuraHandledException('No products to process');
            }
            
            // Calculate quote totals
            QuoteAnalysis analysis = analyzeQuote(productList);
            
            // Route based on total amount
            PaymentResponse paymentResponse;
            
            if (analysis.totalAmount == 0) {
                // $0 total - use Setup Intent for card validation
                paymentResponse = processTrialValidation(analysis, quoteId, cartId);
            } else {
                // Any amount > $0 - create single payment for total
                paymentResponse = processSinglePayment(analysis, quoteId, cartId);
            }
            
            // Format response to match LWC expectations
            result.put('url', paymentResponse.paymentUrl);
            result.put('id', paymentResponse.paymentId);
            result.put('success', true);
            result.put('totalAmount', analysis.totalAmount);
            result.put('itemCount', analysis.itemCount);
            result.put('paymentType', paymentResponse.paymentType);
            
            
            return result;
            
        } catch (Exception e) {
            logError('sendPaymentRequest', e);
            throw new AuraHandledException('Payment processing failed: ' + e.getMessage());
        }
    }
    
    /**
     * @description Analyze quote to get totals and currency
     */
    private static QuoteAnalysis analyzeQuote(List<SBQQ__QuoteLine__c> items) {
        QuoteAnalysis analysis = new QuoteAnalysis();
        
        analysis.totalAmount = 0;
        analysis.itemCount = items.size();
        analysis.curr = items[0]?.CurrencyIsoCode; // Default --------------------------CHANGE------------------
        analysis.hasTrialProducts = false;
        
        Decimal listPriceTotal = 0; // For trial detection
        
        // Calculate totals and detect currency
        for (SBQQ__QuoteLine__c item : items) {
            // Use ListPrice sum for trial detection -----------------------?????????????????????-----------
            Decimal listPriceLineTotal = (item.SBQQ__ListPrice__c ?? 0) * (item.SBQQ__Quantity__c ?? 1);
            listPriceTotal += listPriceLineTotal;
            
            // Use NetTotal for actual payment amount
            analysis.totalAmount += (item.SBQQ__NetTotal__c ?? 0);
            
            if (String.isNotBlank(item.CurrencyIsoCode)) {
                analysis.curr = item.CurrencyIsoCode;
            }
            
            // Check if this is a trial product (based on ListPrice)
            if ((item.SBQQ__ListPrice__c ?? 0) == 0) {
                analysis.hasTrialProducts = true;
            }
        }
        
        // Determine if this should be treated as trial based on ListPrice total
        Boolean isTrial = (listPriceTotal == 0);
        
        // Build description
        analysis.description = 'Quote with ' + analysis.itemCount + ' item(s)';
        if (isTrial) {
            analysis.description = 'Trial access for ' + analysis.itemCount + ' product(s)';
            // For trial, override totalAmount to 0 (even if NetTotal might be different)
            analysis.totalAmount = 0;
        }
        
        return analysis;
    }
    
    /**
     * @description Process $0 quotes with Setup Intent for card validation
     */
    private static PaymentResponse processTrialValidation(QuoteAnalysis analysis, String quoteId, String cartId) {
        PaymentResponse response = new PaymentResponse();
        
        try {
            // Get customer email
            String customerEmail = getCurrentUserEmail();
            
            // Create or get Stripe customer
            String customerId = getOrCreateStripeCustomer(customerEmail);
            
            // Create checkout session in setup mode
            String checkoutUrl = createSetupCheckoutSession(customerId, analysis, quoteId, cartId);
            
            response.paymentUrl = checkoutUrl;
            // response.paymentId = setupIntentId;
            response.paymentType = 'trial_validation';
            
        } catch (Exception e) {
            throw new AuraHandledException('Trial validation setup failed: ' + e.getMessage());
        }
        
        return response;
    }
    
    /**
     * @description Process paid quotes with single payment for total amount
     */
    private static PaymentResponse processSinglePayment(QuoteAnalysis analysis, String quoteId, String cartId) {
        PaymentResponse response = new PaymentResponse();
        
        try {
            // Get customer email
            String customerEmail = getCurrentUserEmail();
            
            // Create checkout session with single line item for total amount
            String checkoutUrl = createPaymentCheckoutSession(analysis, customerEmail, quoteId, cartId);
            
            // Extract session ID from response for tracking
            response.paymentUrl = checkoutUrl;
            response.paymentId = 'checkout_session'; // Will be updated with actual session ID
            response.paymentType = 'single_payment';
            
        } catch (Exception e) {
            throw new AuraHandledException('Single payment processing failed: ' + e.getMessage());
        }
        
        return response;
    }
    
    /**
     * @description Create Setup Intent for $0 quote validation
     */

    //1. I see pre existing quotes for trial products also, so I am also creating opp/quotes for $0 trial products
    //2. If validation succeeds, just enable ordered w/o using webhooks. Also, immediate order placement does not work for ACH since payment will be received in 4-7 days. Also, Cannot - license limitation of B2B users
    //---------------------------->>>>>>>>>>>>>>>>>>>>????????????????????-------------------------------------------
    private static String createSetupIntentForValidation(String customerId, QuoteAnalysis analysis, String quoteId) {
        String requestBody = 'customer=' + EncodingUtil.urlEncode(customerId, 'UTF-8') +
                           '&payment_method_types[]=card' +
                           '&usage=off_session' +
                           '&description=' + EncodingUtil.urlEncode(analysis.description, 'UTF-8') +
                           '&metadata[quoteId]=' + EncodingUtil.urlEncode(quoteId, 'UTF-8') +
                           '&metadata[source]=salesforce_b2b_commerce' +
                           '&metadata[type]=trial_validation' +
                           '&metadata[itemCount]=' + analysis.itemCount;
        
        Map<String, Object> response = makeStripeAPICall('/v1/setup_intents', 'POST', requestBody);
        return (String) response.get('id');
    }
    
    /**
     * @description Create clean setup checkout session without confusing save checkbox
     */
    private static String createSetupCheckoutSession(String customerId, QuoteAnalysis analysis, String quoteId, String cartId) {
        String successUrl = getSuccessUrl(quoteId);
        String cancelUrl = getCancelUrl();

        String requestBody = 'mode=setup' +
            '&customer=' + EncodingUtil.urlEncode(customerId, 'UTF-8') +
            '&success_url=' + EncodingUtil.urlEncode(successUrl, 'UTF-8') +
            '&cancel_url=' + EncodingUtil.urlEncode(cancelUrl, 'UTF-8') +
            '&expires_at=' + (System.now().addHours(24).getTime() / 1000) +
            '&billing_address_collection=required' +
            '&payment_method_types[]=card' +
            // ✅ Metadata will be attached to the auto-created SetupIntent
            '&metadata[quoteId]=' + EncodingUtil.urlEncode(quoteId, 'UTF-8') +
            '&metadata[cartId]=' + EncodingUtil.urlEncode(cartId, 'UTF-8') +
            '&metadata[source]=salesforce_b2b_commerce' +
            '&metadata[purpose]=trial_validation' +
            '&metadata[itemCount]=' + analysis.itemCount +
            '&custom_text[submit][message]=' + 
            EncodingUtil.urlEncode('🎉 No charges today - Start your free trial immediately!', 'UTF-8');

        Map<String, Object> response = makeStripeAPICall('/v1/checkout/sessions', 'POST', requestBody);
        return (String) response.get('url');
    }
    
    /**
     * @description Create checkout session for single payment (any amount > $0)
     */
    private static String createPaymentCheckoutSession(QuoteAnalysis analysis, String customerEmail, String quoteId, String cartId) {
        String successUrl = getSuccessUrl(quoteId);
        String cancelUrl = getCancelUrl();
        
        // Convert to cents
        Integer amountInCents = Math.round(analysis.totalAmount * CENTS_MULTIPLIER);
        
        String requestBody = 'mode=payment' +
                           '&success_url=' + EncodingUtil.urlEncode(successUrl, 'UTF-8') +
                           '&cancel_url=' + EncodingUtil.urlEncode(cancelUrl, 'UTF-8') +
                           '&customer_email=' + EncodingUtil.urlEncode(customerEmail, 'UTF-8') +
                           // Save payment method for future use
                           '&payment_intent_data[setup_future_usage]=off_session' +
                           // Single line item for total amount
                           '&line_items[0][price_data][currency]=' + EncodingUtil.urlEncode(analysis.curr.toLowerCase(), 'UTF-8') +
                           '&line_items[0][price_data][product_data][name]=' + EncodingUtil.urlEncode(analysis.description, 'UTF-8') +
                           '&line_items[0][price_data][unit_amount]=' + amountInCents +
                           '&line_items[0][quantity]=1' +
                           // Metadata
                           '&metadata[quoteId]=' + EncodingUtil.urlEncode(quoteId, 'UTF-8') +
                           '&metadata[cartId]=' + EncodingUtil.urlEncode(cartId, 'UTF-8') +
                           '&metadata[source]=salesforce_b2b_commerce' +
                           '&metadata[itemCount]=' + analysis.itemCount +
                           '&metadata[totalAmount]=' + analysis.totalAmount;
        
        Map<String, Object> response = makeStripeAPICall('/v1/checkout/sessions', 'POST', requestBody);
        return (String) response.get('url');
    }
    
    /**
     * @description Get or create Stripe customer - simplified
     */
    private static String getOrCreateStripeCustomer(String email) {
        // STEP 1: First, search for existing customer
        String existingCustomerId = findExistingCustomer(email);
        
        if (String.isNotBlank(existingCustomerId)) {
            System.debug('Found existing customer: ' + existingCustomerId + ' for email: ' + email);
            return existingCustomerId;
        }
        
        // STEP 2: Only create if no existing customer found
        String requestBody = 'email=' + EncodingUtil.urlEncode(email, 'UTF-8') +
                           '&metadata[source]=salesforce_b2b_commerce';
        
        try {
            Map<String, Object> response = makeStripeAPICall('/v1/customers', 'POST', requestBody);
            String newCustomerId = (String) response.get('id');
            System.debug('Created new customer: ' + newCustomerId + ' for email: ' + email);
            return newCustomerId;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to create customer: ' + e.getMessage());
        }
    }
    
    /**
     * @description Find existing customer if creation fails
     */
    private static String findExistingCustomer(String email) {
        try {
            // Use the list endpoint instead of search for better reliability
            String endpoint = '/v1/customers?email=' + EncodingUtil.urlEncode(email, 'UTF-8') + '&limit=1';
            
            Map<String, Object> response = makeStripeAPICall(endpoint, 'GET', null);
            
            List<Object> customers = (List<Object>) response.get('data');   
            if (customers != null && !customers.isEmpty()) {
                Map<String, Object> customer = (Map<String, Object>) customers[0];
                return (String) customer.get('id');
            }
            
            return null; // No existing customer found
            
        } catch (Exception e) {
            System.debug('Error finding existing customer: ' + e.getMessage());
            return null; // Treat as no existing customer
        }
    }
    
    /**
     * @description Make Stripe API call - keeping original implementation
     */
    private static Map<String, Object> makeStripeAPICall(String endpoint, String method, String body) {
        HttpRequest request = new HttpRequest();
        
        // Handle full URL vs endpoint
        String fullUrl = endpoint.startsWith('http') ? endpoint : baseURL + endpoint;
        request.setEndpoint(fullUrl);
        request.setMethod(method);
        
        // Set headers
        String authHeader = 'Basic ' + EncodingUtil.base64Encode(Blob.valueOf(secretKey + ':'));
        request.setHeader('Authorization', authHeader);
        request.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        request.setHeader('Stripe-Version', '2023-10-16');
        
        if (String.isNotBlank(body)) {
            request.setBody(body);
        }
        
        Http http = new Http();
        HttpResponse response = http.send(request);
        
        if (response.getStatusCode() >= 200 && response.getStatusCode() < 300) {
            return (Map<String, Object>) JSON.deserializeUntyped(response.getBody());
        } else {
            Map<String, Object> errorResponse = (Map<String, Object>) JSON.deserializeUntyped(response.getBody());
            Map<String, Object> error = (Map<String, Object>) errorResponse.get('error');
            String errorMessage = error != null ? (String) error.get('message') : 'Unknown error';
            throw new AuraHandledException('Stripe API Error: ' + errorMessage);
        }
    }
    
    
    /**
     * @description Get current user email - keeping original implementation
     */
    private static String getCurrentUserEmail() {
        try {
            User currentUser = [SELECT Email FROM User WHERE Id = :UserInfo.getUserId() 
                LIMIT 1
            ];
            return currentUser.Email;
        } catch (Exception e) {
            return 'Shubham.m@etg.digital'; // Fallback
        }
    }
    
    /**
     * @description Get success URL - updated for quote flow
     */
    private static String getSuccessUrl(String quoteId) {
        String baseUrl = 'https://glsft2--ma.sandbox.my.site.com/insightsoftwareb2bstore';
        return baseUrl + '/isw-order-confirmation';
    }
    
    /**
     * @description Get cancel URL - keeping original implementation
     */
    private static String getCancelUrl() {
        String baseUrl = 'https://glsft2--ma.sandbox.my.site.com/insightsoftwareb2bstore';
        return baseUrl + '/checkout';
    }
    
    /**
     * @description Log error for monitoring - keeping original implementation
     */
    private static void logError(String methodName, Exception e) {
        System.debug(LoggingLevel.ERROR, 'Error in ' + methodName + ': ' + e.getMessage());
        System.debug(LoggingLevel.ERROR, 'Stack Trace: ' + e.getStackTraceString());
    }
    
    /**
     * @description Helper class for quote analysis
     */
    private class QuoteAnalysis {
        public Decimal totalAmount { get; set; }
        public String curr { get; set; }
        public Integer itemCount { get; set; }
        public String description { get; set; }
        public Boolean hasTrialProducts { get; set; }
    }
    
    /**
     * @description Helper class for payment response - keeping original structure
     */
    private class PaymentResponse {
        public String paymentUrl { get; set; }
        public String paymentId { get; set; }
        public String paymentType { get; set; }
    }
}