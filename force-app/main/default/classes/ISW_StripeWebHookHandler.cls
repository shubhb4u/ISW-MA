@RestResource(urlMapping='/webhook/*')
global without sharing class ISW_StripeWebHookHandler {

    private static final String WEBHOOK_SECRET = 'whsec_Di2YMNn179BVlIK1FtN1gIfoFrkxWBuw';

    @HttpPost
    global static void handleWebhook() {
        try {
            RestRequest req = RestContext.request;
            String payload = req.requestBody.toString();
            String stripeSignature = req.headers.get('Stripe-Signature');

            if (String.isEmpty(stripeSignature)) {
                RestContext.response.statusCode = 401;
                RestContext.response.responseBody = Blob.valueOf('Unauthorized: Missing signature');
                return;
            }

            if (!verifyStripeSignature(payload, stripeSignature)) {
                RestContext.response.statusCode = 401;
                RestContext.response.responseBody = Blob.valueOf('Unauthorized: Invalid signature');
                return;
            }

            Map<String, Object> event = (Map<String, Object>) JSON.deserializeUntyped(payload);

            if (event == null || !event.containsKey('type') || !event.containsKey('data')) {
                RestContext.response.statusCode = 400;
                RestContext.response.responseBody = Blob.valueOf('Error: Invalid event data');
                return;
            }

            String eventType = (String) event.get('type');
            String eventId = (String) event.get('id');
            Map<String, Object> eventData = (Map<String, Object>) event.get('data');
            Map<String, Object> stripeObject = eventData != null ? (Map<String, Object>) eventData.get('object') : null;

            System.debug('🔹 Event Type: ' + eventType);
            System.debug('🔹 Event ID: ' + eventId);

            if (stripeObject == null) {
                RestContext.response.statusCode = 400;
                RestContext.response.responseBody = Blob.valueOf('Error: Missing object');
                return;
            }

            // Route to handlers
            switch on eventType {
                when 'checkout.session.completed', 'checkout.session.async_payment_succeeded' {
                    // ✅ Creates master record AND triggers enrichment
                    handleCheckoutSessionCompleted(stripeObject, eventId);
                }
                when 'checkout.session.async_payment_failed' {
                    handleCheckoutSessionAsyncPaymentFailed(stripeObject, eventId);
                }
                when 'payment_intent.payment_failed' {
                    handlePaymentIntentFailed(stripeObject, eventId);
                }
            }

            RestContext.response.statusCode = 200;
            RestContext.response.responseBody = Blob.valueOf('Success');
            
        } catch (Exception e) {
            System.debug('❌ Error: ' + e.getMessage());
            System.debug('Stack: ' + e.getStackTraceString());
            RestContext.response.statusCode = 500;
            RestContext.response.responseBody = Blob.valueOf('Error: ' + e.getMessage());
        }
    }

    // ============================================================================
    // MASTER RECORD CREATOR: checkout.session.completed
    // ============================================================================
    private static void handleCheckoutSessionCompleted(Map<String, Object> stripeObject, String eventId) {
        System.debug('🔹 Processing checkout.session.completed (MASTER CREATOR)');
        
        String sessionId = (String) stripeObject.get('id');
        String paymentIntentId = (String) stripeObject.get('payment_intent');
        String setupIntentId = (String) stripeObject.get('setup_intent');
        String customerId = (String) stripeObject.get('customer');
        String paymentStatus = (String) stripeObject.get('payment_status');
        String mode = (String) stripeObject.get('mode');
        String curr = (String) stripeObject.get('currency');
        
        // Extract metadata
        String quoteId = null;
        String cartId = null;
        if (stripeObject.containsKey('metadata')) {
            Map<String, Object> metadata = (Map<String, Object>) stripeObject.get('metadata');
            if (metadata != null) {
                quoteId = (String) metadata.get('quoteId');
                cartId = (String) metadata.get('cartId');
            }
        }
    
        if (String.isEmpty(quoteId)) {
            System.debug('⚠️ No quoteId - skipping');
            return;
        }
    
        // Create master record (NO CALLOUTS!)
        ISW_Order_Payment_Summary__c paymentLog = new ISW_Order_Payment_Summary__c(
            ISW_Stripe_Session_Id__c = sessionId
        );
        
        paymentLog.ISW_Stripe_Setup_Intent__c = setupIntentId;
        paymentLog.ISW_Stripe_Payment_Intent__c = paymentIntentId;
        paymentLog.ISW_Stripe_Customer_ID__c = customerId;
        paymentLog.ISW_Quote__c = quoteId;
        paymentLog.ISW_Cart_ID__c = cartId;
        paymentLog.ISW_Payment_Type__c = mode;
        paymentLog.ISW_Transaction_Date__c = System.now();
        
        // Extract amount
        if (stripeObject.containsKey('amount_total') && stripeObject.get('amount_total') != null) {
            Decimal amountCents = (Decimal) stripeObject.get('amount_total');
            paymentLog.ISW_Amount__c = amountCents / 100.0;
        }
        
        if (String.isNotBlank(curr)) {
            paymentLog.ISW_Payment_Currency__c = curr.toUpperCase();
        }
        
        // Extract payment method type
        List<Object> paymentMethodTypes = (List<Object>) stripeObject.get('payment_method_types');
        if (paymentMethodTypes != null && !paymentMethodTypes.isEmpty()) {
            paymentLog.ISW_Payment_Method_Type__c = (String) paymentMethodTypes[0];
        }
        
        // Set status
        Boolean shouldPublishEvent = false;
        
        if (mode == 'setup') {
            if (paymentStatus == 'no_payment_required') {
                paymentLog.ISW_Payment_Status__c = 'Succeeded';
                paymentLog.ISW_Amount__c = 0;
                shouldPublishEvent = true;
            }
        } else if (mode == 'payment') {
            if (paymentStatus == 'paid') {
                paymentLog.ISW_Payment_Status__c = 'Processing';
                shouldPublishEvent = true;
            } else if (paymentStatus == 'unpaid') {
                paymentLog.ISW_Payment_Status__c = 'Pending ACH Confirmation';
            }
        }
        
        paymentLog.ISW_Last_WebHook_Event__c = 'checkout.session.completed';
        paymentLog.ISW_Webhook_Processed_Date__c = System.now();
        
        // Store payload
        try {
            String logJson = JSON.serializePretty(stripeObject);
            if (logJson.length() > 32768) {
                paymentLog.ISW_Integration_Log__c = logJson.substring(0, 32765) + '...';
            } else {
                paymentLog.ISW_Integration_Log__c = logJson;
            }
        } catch (Exception e) {
            System.debug('⚠️ Could not serialize: ' + e.getMessage());
        }
    
        try {
            Schema.SObjectField extIdField = ISW_Order_Payment_Summary__c.ISW_Stripe_Session_Id__c;
            Database.upsert(paymentLog, extIdField, false);
            
            System.debug('✅ Created master payment log');
        } catch (Exception e) {
            System.debug('❌ Error: ' + e.getMessage());
            return;
        }
    
        // ✅ NOW ENQUEUE ENRICHMENT - Master record exists, fetch details from Stripe API
        if (String.isNotBlank(paymentIntentId) || String.isNotBlank(setupIntentId)) {
            System.debug('📤 Queuing enrichment job to fetch from Stripe API');
            System.enqueueJob(new ISW_StripeWebhookEnrichment(
                sessionId,
                paymentIntentId, 
                setupIntentId
            ));
        }
        
        // Publish event
        if (shouldPublishEvent) {
            publishOrderActivationEvent(quoteId, cartId, paymentLog.Id);
        }
    }


    private static void handleCheckoutSessionAsyncPaymentFailed(Map<String, Object> stripeObject, String eventId) {
        System.debug('🔹 Processing async_payment_failed');
        
        String sessionId = (String) stripeObject.get('id');
        
        List<ISW_Order_Payment_Summary__c> logs = [
            SELECT Id FROM ISW_Order_Payment_Summary__c
            WHERE ISW_Stripe_Session_Id__c = :sessionId
            LIMIT 1
        ];

        if (!logs.isEmpty()) {
            ISW_Order_Payment_Summary__c log = logs[0];
            log.ISW_Payment_Status__c = 'Failed';
            log.ISW_Error_Message__c = 'ACH payment failed';
            log.ISW_Last_WebHook_Event__c = 'checkout.session.async_payment_failed';
            update log;
        }
    }

    private static void handlePaymentIntentFailed(Map<String, Object> stripeObject, String eventId) {
        System.debug('🔹 Processing payment_intent.payment_failed');
        
        String paymentIntentId = (String) stripeObject.get('id');
        
        List<ISW_Order_Payment_Summary__c> logs = [
            SELECT Id FROM ISW_Order_Payment_Summary__c
            WHERE ISW_Stripe_Payment_Intent__c = :paymentIntentId
            LIMIT 1
        ];

        if (!logs.isEmpty()) {
            ISW_Order_Payment_Summary__c log = logs[0];
            log.ISW_Payment_Status__c = 'Failed';
            
            Map<String, Object> lastError = (Map<String, Object>) stripeObject.get('last_payment_error');
            if (lastError != null) {
                log.ISW_Error_Code__c = (String) lastError.get('code');
                log.ISW_Error_Message__c = (String) lastError.get('message');
            }
            
            log.ISW_Last_WebHook_Event__c = 'payment_intent.payment_failed';
            update log;
        }
    }

    // ============================================================================
    // PLATFORM EVENT
    // ============================================================================
    private static void publishOrderActivationEvent(String quoteId, String cartId, Id paymentLogId) {
        if (String.isBlank(quoteId)) return;

        try {
            ISW_Stripe_Payment_Event__e event = new ISW_Stripe_Payment_Event__e(
                Quote_Id__c = quoteId,
                ISW_Cart_Id__c = cartId
            );
            
            Database.SaveResult result = EventBus.publish(event);
            if (result.isSuccess()) {
                System.debug('✅ Event published');
            }
        } catch (Exception e) {
            System.debug('❌ Event error: ' + e.getMessage());
        }
    }

    // ============================================================================
    // SIGNATURE VERIFICATION
    // ============================================================================
    private static Boolean verifyStripeSignature(String payload, String stripeSignature) {
        if (String.isEmpty(stripeSignature) || String.isEmpty(payload)) {
            return false;
        }

        try {
            Map<String, String> signatureElements = new Map<String, String>();
            String[] signatureParts = stripeSignature.split(',');
            
            for (String part : signatureParts) {
                String[] keyValue = part.trim().split('=', 2);
                if (keyValue.size() == 2) {
                    signatureElements.put(keyValue[0].trim(), keyValue[1].trim());
                }
            }

            String timestamp = signatureElements.get('t');
            String signature = signatureElements.get('v1');

            if (String.isEmpty(timestamp) || String.isEmpty(signature)) {
                return false;
            }

            Long currentTime = System.currentTimeMillis() / 1000;
            Long signatureTime = Long.valueOf(timestamp);
            if (Math.abs(currentTime - signatureTime) > 300) {
                System.debug('⚠️ Timestamp outside tolerance');
            }

            String signedPayload = timestamp + '.' + payload;
            String expectedSignature = generateHMAC(signedPayload, WEBHOOK_SECRET);
            
            return secureCompare(signature, expectedSignature);

        } catch (Exception e) {
            System.debug('❌ Signature error: ' + e.getMessage());
            return false;
        }
    }

    private static String generateHMAC(String data, String secret) {
        Blob hmac = Crypto.generateMac('HmacSHA256', 
                                     Blob.valueOf(data), 
                                     Blob.valueOf(secret));
        return EncodingUtil.convertToHex(hmac).toLowerCase();
    }

    private static Boolean secureCompare(String a, String b) {
        if (a == null || b == null || a.length() != b.length()) {
            return false;
        }
        
        Integer result = 0;
        for (Integer i = 0; i < a.length(); i++) {
            result |= a.charAt(i) ^ b.charAt(i);
        }
        return result == 0;
    }
}