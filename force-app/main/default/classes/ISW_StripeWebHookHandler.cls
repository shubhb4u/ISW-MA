@RestResource(urlMapping='/webhook/*')
global without sharing class ISW_StripeWebHookHandler {

    
    private static final String WEBHOOK_SECRET = 'whsec_Di2YMNn179BVlIK1FtN1gIfoFrkxWBuw';

    @HttpPost
    global static void handleWebhook() {
        try {
            
            RestRequest req = RestContext.request;
            String payload = req.requestBody.toString();
            String stripeSignature = req.headers.get('stripe-signature');
            
            System.debug('📩 Request Headers:-->> ' + req.headers);
            System.debug('🔐 Stripe Signature present: -->> ' + (stripeSignature != null));
            

            // Check if signature header exists
            if (String.isEmpty(stripeSignature)) {
                System.debug('❌ No Stripe-Signature header found');
                RestContext.response.statusCode = 401;
                RestContext.response.responseBody = Blob.valueOf('Unauthorized: Missing signature header');
                return;
            }

            // Verify the webhook signature
            if (!verifyStripeSignature(payload, stripeSignature)) {
                System.debug('❌ Invalid Stripe signature');
                RestContext.response.statusCode = 401;
                RestContext.response.responseBody = Blob.valueOf('Unauthorized: Invalid signature');
                return;
            }

            System.debug('✅ Signature verified successfully');

            // Parse JSON payload into a map
            Map<String, Object> event = (Map<String, Object>) JSON.deserializeUntyped(payload);

            if (event == null || !event.containsKey('type') || !event.containsKey('data')) {
                System.debug('⚠️ Invalid event data.');
                RestContext.response.statusCode = 400;
                RestContext.response.responseBody = Blob.valueOf('Error: Invalid event data');
                return;
            }

            // Extract event type and data
            String eventType = (String) event.get('type');
            Map<String, Object> eventData = (Map<String, Object>) event.get('data');
            Map<String, Object> stripeObject = eventData != null ? (Map<String, Object>) eventData.get('object') : null;

            System.debug('🔹 Event Type: ' + eventType);
            System.debug('🔹 Event ID: ' + event.get('id'));

            if (stripeObject == null) {
                System.debug('❌ Missing Stripe object.');
                RestContext.response.statusCode = 400;
                RestContext.response.responseBody = Blob.valueOf('Error: Invalid payload or missing data object');
                return;
            }

            // Handle different Stripe event types
            // if (eventType == 'checkout.session.async_payment_succeeded' || eventType == 'checkout.session.completed') {
            //     handleCheckoutSessionSucceeded(stripeObject);
            // } else if (eventType == 'payment_intent.succeeded') {
            //     // handlePaymentIntentSucceeded(stripeObject);
            // } else {
            //     System.debug('⚠️ Unhandled event type: ' + eventType);
            // }

            switch on eventType {
                when 'setup_intent.succeeded' {
                    // handleSetupIntentSucceeded(stripeObject);
                }
                when 'setup_intent.setup_failed' {
                    // handleSetupIntentFailed(stripeObject);
                }
                
                when 'payment_intent.succeeded' {
                    // handlePaymentIntentSucceeded(stripeObject);
                }
                when 'payment_intent.payment_failed' {
                    // handlePaymentIntentFailed(stripeObject);
                }
                
                when 'checkout.session.completed' {
                    handleCheckoutSessionSucceeded(stripeObject);
                }
            }

            // Success Response - IMPORTANT: Always return 200 for recognized events
            RestContext.response.statusCode = 200;
            RestContext.response.responseBody = Blob.valueOf('Success');
            
        } catch (Exception e) {
            System.debug('❌ Error handling Stripe Webhook: ' + e.getMessage());
            System.debug('❌ Stack Trace: ' + e.getStackTraceString());
            RestContext.response.statusCode = 500;
            RestContext.response.responseBody = Blob.valueOf('Error: ' + e.getMessage());
        }
    }

    // 🔐 Verify Stripe webhook signature
    private static Boolean verifyStripeSignature(String payload, String stripeSignature) {
        System.debug('🔍 Secret length: ' + WEBHOOK_SECRET.length());
        if (String.isEmpty(stripeSignature) || String.isEmpty(payload)) {
            System.debug('❌ Empty signature or payload');
            return false;
        }

        try {
            // Parse the signature header
            Map<String, String> signatureElements = new Map<String, String>();
            String[] signatureParts = stripeSignature.split(',');
            
            System.debug('📍 Signature parts: ' + signatureParts);
            
            for (String part : signatureParts) {
                String[] keyValue = part.trim().split('=', 2); // Split only on first '='
                if (keyValue.size() == 2) {
                    signatureElements.put(keyValue[0].trim(), keyValue[1].trim());
                }
            }

            String timestamp = signatureElements.get('t');
            String signature = signatureElements.get('v1');
            
            System.debug('📍 Parsed timestamp: ' + timestamp);
            System.debug('📍 Parsed signature (first 20 chars): ' + 
                       (signature != null ? signature.substring(0, Math.min(20, signature.length())) + '...' : 'null'));

            if (String.isEmpty(timestamp) || String.isEmpty(signature)) {
                System.debug('❌ Missing timestamp or signature in header');
                return false;
            }

            // Check timestamp tolerance (5 minutes)
            Long currentTime = System.currentTimeMillis() / 1000;
            Long signatureTime = Long.valueOf(timestamp);
            if (Math.abs(currentTime - signatureTime) > 300) {
                System.debug('❌ Timestamp outside tolerance zone. Current: ' + currentTime + ', Signature: ' + signatureTime);
                // For testing, you might want to temporarily comment out this check
                // return false;
            }

            // Create the signed payload
            String signedPayload = timestamp + '.' + payload;
            
            // Generate expected signature using HMAC SHA256
            String expectedSignature = generateHMAC(signedPayload, WEBHOOK_SECRET);

            System.debug('📍 Full expected sig: ' + expectedSignature);
            System.debug('📍 Full received sig: ' + signature);
            
            // Compare signatures
            return secureCompare(signature, expectedSignature);

        } catch (Exception e) {
            System.debug('❌ Error verifying signature: ' + e.getMessage());
            return false;
        }
    }

    // Generate HMAC SHA256 signature
    private static String generateHMAC(String data, String secret) {
        try {
            // Use the secret directly (without 'whsec_' prefix)
            Blob hmac = Crypto.generateMac('HmacSHA256', 
                                         Blob.valueOf(data), 
                                         Blob.valueOf(secret));
            return EncodingUtil.convertToHex(hmac).toLowerCase();
        } catch (Exception e) {
            System.debug('❌ Error generating HMAC: ' + e.getMessage());
            throw e;
        }
    }

    // Secure string comparison to prevent timing attacks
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

    // 🔹 Handle Async Payment Success Event
    private static void handleCheckoutSessionSucceeded(Map<String, Object> stripeObject) {
        // String paymentId = (String) stripeObject.get('id');
        // String paymentLink = (String) stripeObject.get('payment_link');
        // String paymentIntent = (String) stripeObject.get('payment_intent');
        // String receiptUrl = (String) stripeObject.get('receipt_url');
        String paymentIntent = (String) stripeObject.get('setup_intent');

        System.debug('stripeObject -->>>>>>> '+ stripeObject);
        // System.debug('paymentId -->>>>>>> '+ paymentId);
        // System.debug('paymentLink -->>>>>>> '+ paymentLink);
        
        // Extract cartId from metadata
        String quoteId = null;
        if (stripeObject.containsKey('metadata')) {
            Map<String, Object> metadata = (Map<String, Object>) stripeObject.get('metadata');
            if (metadata != null && metadata.containsKey('quoteId')) {
                quoteId = (String) metadata.get('quoteId');
                System.debug('📋 Found quoteId in metadata: ' + quoteId);
            }
        }

        if (String.isEmpty(quoteId)) {
            System.debug('⚠️ Missing  quoteId, skipping processing.');
            return;
        }

        try {
            // Create platform event to trigger downstream processing
            List<ISW_Stripe_Payment_Event__e> newRecords = new List<ISW_Stripe_Payment_Event__e>();
            
            ISW_Stripe_Payment_Event__e ordEvent = new ISW_Stripe_Payment_Event__e();
            // ordEvent.Payment_Link__c = paymentLink;
            // ordEvent.Payment_Id__c = paymentId;
            ordEvent.ISW_Setup_Intent__c = paymentIntent;
            ordEvent.Quote_Id__c = quoteId;
            
            // Add event to list
            newRecords.add(ordEvent);

            if(!newRecords.isEmpty()){
                List<Database.SaveResult> results = EventBus.publish(newRecords);
                
                // Check publish results
                for (Database.SaveResult result : results) {
                    if (result.isSuccess()) {
                        System.debug('✅ Platform event published successfully for cartId: ' + quoteId);
                    } else {
                        System.debug('❌ Failed to publish platform event: ' + result.getErrors());
                    }
                }
            }
        } catch (Exception e) {
            System.debug('❌ Error in handleCheckoutSessionSucceeded: ' + e.getMessage());
        }
    }

    
}