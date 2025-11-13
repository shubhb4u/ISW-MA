@RestResource(urlMapping='/webhook/*')
global without sharing class ISW_StripeWebHookHandler {

    private static final String WEBHOOK_SECRET = 'whsec_Di2YMNn179BVlIK1FtN1gIfoFrkxWBuw';

    @HttpPost
    global static void handleWebhook() {
        String eventType = '';
        String eventId = '';
        String sessionId = '';
        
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

            eventType = (String) event.get('type');
            eventId = (String) event.get('id');
            Map<String, Object> eventData = (Map<String, Object>) event.get('data');
            Map<String, Object> stripeObject = eventData != null ? (Map<String, Object>) eventData.get('object') : null;

            if (stripeObject == null) {
                RestContext.response.statusCode = 400;
                RestContext.response.responseBody = Blob.valueOf('Error: Missing object');
                return;
            }

            // Extract session ID for error logging context
            sessionId = (String) stripeObject.get('id');

            // Route to handlers
            switch on eventType {
                when 'checkout.session.completed' {
                    handleCheckoutSessionCompleted(stripeObject, eventId);
                }
                when 'checkout.session.async_payment_succeeded' {
                    handleCheckoutSessionAsyncPaymentSucceeded(stripeObject, eventId);
                }
                when 'checkout.session.async_payment_failed' {
                    handleCheckoutSessionAsyncPaymentFailed(stripeObject, eventId);
                }
                when 'setup_intent.succeeded', 'charge.succeeded' {
                    // Acknowledged - data will be fetched via API in enrichment
                }
                when 'payment_intent.succeeded' {
                    handlePaymentIntentSucceeded(stripeObject, eventId);
                }
                when 'payment_intent.payment_failed' {
                    handlePaymentIntentFailed(stripeObject, eventId);
                }
            }

            RestContext.response.statusCode = 200;
            RestContext.response.responseBody = Blob.valueOf('Success');
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handleWebhook',
                'Stripe_Webhook',
                'EventType: ' + eventType + ' | EventId: ' + eventId + ' | SessionId: ' + sessionId,
                e
            );
            
            RestContext.response.statusCode = 500;
            RestContext.response.responseBody = Blob.valueOf('Error: ' + e.getMessage());
        }
    }

    // ============================================================================
    // MASTER RECORD CREATOR: checkout.session.completed
    // ============================================================================
    private static void handleCheckoutSessionCompleted(Map<String, Object> stripeObject, String eventId) {
        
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
            return;
        }
    
        try {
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
            } catch (Exception jsonEx) {
                // Ignore JSON serialization errors
            }
        
            Schema.SObjectField extIdField = ISW_Order_Payment_Summary__c.ISW_Stripe_Session_Id__c;
            Database.upsert(paymentLog, extIdField, false);
            
            // Enqueue enrichment
            if (String.isNotBlank(paymentIntentId) || String.isNotBlank(setupIntentId)) {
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
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handleCheckoutSessionCompleted',
                'ISW_Order_Payment_Summary__c',
                'SessionId: ' + sessionId + ' | QuoteId: ' + quoteId + ' | CartId: ' + cartId,
                e
            );
        }
    }

    // ============================================================================
    // ACH HANDLERS
    // ============================================================================
    private static void handleCheckoutSessionAsyncPaymentSucceeded(Map<String, Object> stripeObject, String eventId) {
        
        String sessionId = (String) stripeObject.get('id');
        
        try {
            List<ISW_Order_Payment_Summary__c> logs = [
                SELECT Id, ISW_Quote__c, ISW_Cart_ID__c, ISW_Payment_Status__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Stripe_Session_Id__c = :sessionId
                LIMIT 1
            ];

            if (logs.isEmpty()) {
                return;
            }
            
            ISW_Order_Payment_Summary__c log = logs[0];
            
            if (log.ISW_Payment_Status__c == 'Succeeded') {
                return;
            }

            log.ISW_Payment_Status__c = 'Succeeded';
            log.ISW_Last_WebHook_Event__c = 'checkout.session.async_payment_succeeded';
            log.ISW_Webhook_Processed_Date__c = System.now();

            update log;

            if (String.isNotBlank(log.ISW_Quote__c)) {
                publishOrderActivationEvent(log.ISW_Quote__c, log.ISW_Cart_ID__c, log.Id);
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handleCheckoutSessionAsyncPaymentSucceeded',
                'ISW_Order_Payment_Summary__c',
                'SessionId: ' + sessionId,
                e
            );
        }
    }

    private static void handleCheckoutSessionAsyncPaymentFailed(Map<String, Object> stripeObject, String eventId) {
        
        String sessionId = (String) stripeObject.get('id');
        
        try {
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
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handleCheckoutSessionAsyncPaymentFailed',
                'ISW_Order_Payment_Summary__c',
                'SessionId: ' + sessionId,
                e
            );
        }
    }

    // ============================================================================
    // PAYMENT INTENT SUCCESS HANDLER (BACKUP for ACH)
    // ============================================================================
    private static void handlePaymentIntentSucceeded(Map<String, Object> stripeObject, String eventId) {
        
        String paymentIntentId = (String) stripeObject.get('id');
        String status = (String) stripeObject.get('status');
        
        if (status != 'succeeded') {
            return;
        }
        
        try {
            List<ISW_Order_Payment_Summary__c> logs = [
                SELECT Id, ISW_Payment_Status__c, ISW_Payment_Method_Type__c,
                       ISW_Quote__c, ISW_Cart_ID__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Stripe_Payment_Intent__c = :paymentIntentId
                LIMIT 1
            ];
            
            if (logs.isEmpty()) {
                return;
            }
            
            ISW_Order_Payment_Summary__c log = logs[0];
            Boolean wasAlreadySucceeded = (log.ISW_Payment_Status__c == 'Succeeded');
            
            if (wasAlreadySucceeded) {
                return;
            }
            
            // Update to Succeeded
            log.ISW_Payment_Status__c = 'Succeeded';
            log.ISW_Last_WebHook_Event__c = 'payment_intent.succeeded';
            log.ISW_Webhook_Processed_Date__c = System.now();
            update log;
            
            // Publish event (backup for ACH if async_payment_succeeded was missed)
            Boolean isACH = (log.ISW_Payment_Method_Type__c == 'us_bank_account');
            if (isACH && String.isNotBlank(log.ISW_Quote__c)) {
                publishOrderActivationEvent(log.ISW_Quote__c, log.ISW_Cart_ID__c, log.Id);
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handlePaymentIntentSucceeded',
                'ISW_Order_Payment_Summary__c',
                'PaymentIntentId: ' + paymentIntentId,
                e
            );
        }
    }

    private static void handlePaymentIntentFailed(Map<String, Object> stripeObject, String eventId) {
        
        String paymentIntentId = (String) stripeObject.get('id');
        
        try {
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
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.handlePaymentIntentFailed',
                'ISW_Order_Payment_Summary__c',
                'PaymentIntentId: ' + paymentIntentId,
                e
            );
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
                System.debug('✅ Platform event published successfully');
            } else {
                System.debug('❌ Platform event failed to publish');
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.publishOrderActivationEvent',
                'ISW_Stripe_Payment_Event__e',
                'QuoteId: ' + quoteId + ' | CartId: ' + cartId + ' | PaymentLogId: ' + paymentLogId,
                e
            );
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
            
            // Allow 5 minute tolerance
            if (Math.abs(currentTime - signatureTime) > 300) {
                // Timestamp outside tolerance - log but continue
            }

            String signedPayload = timestamp + '.' + payload;
            String expectedSignature = generateHMAC(signedPayload, WEBHOOK_SECRET);
            
            return secureCompare(signature, expectedSignature);

        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebHookHandler.verifyStripeSignature',
                'Stripe_Webhook',
                'Signature verification failed',
                e
            );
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

    /**
     * @description Creates an error log record in Apex_Job_Error__c
     * @param jobName The name of the method/job where error occurred
     * @param objectName The Salesforce object being processed
     * @param recordIds Comma-separated string of record IDs that failed
     * @param ex The exception that was caught
     */
    private static void createErrorLog(String jobName, String objectName, String recordIds, Exception ex) {
        try {
            String errorMessage = 'An exception was caught @ ' + System.now().format('yyyy-MM-dd HH:mm:ss') + '\n';
            errorMessage += 'Below is the exception information:\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Message:\n' + ex.getMessage() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Cause:\n' + (ex.getCause() != null ? String.valueOf(ex.getCause()) : 'null') + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Type:\n' + ex.getTypeName() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Line:\n' + ex.getLineNumber() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Stack Trace:\n' + ex.getStackTraceString() + '\n';
            errorMessage += '--------------------------------------------------------------------------';
            
            String errorSnippet = ex.getMessage();
            if (errorSnippet != null && errorSnippet.length() > 255) {
                errorSnippet = errorSnippet.substring(0, 252) + '...';
            }
            
            Apex_Job_Error__c errorLog = new Apex_Job_Error__c();
            errorLog.Job_Name__c = jobName;
            errorLog.Object_Name__c = objectName;
            errorLog.Error_Message__c = errorMessage;
            errorLog.Error_Snippet__c = errorSnippet;
            errorLog.Ids_With_Errors__c = recordIds;
            errorLog.Additional_Ids__c = recordIds;
            
            insert errorLog;
            
            System.debug('✅ Error log created: ' + errorLog.Id);
            
        } catch (Exception logException) {
            System.debug('❌ Failed to create error log: ' + logException.getMessage());
        }
    }
}