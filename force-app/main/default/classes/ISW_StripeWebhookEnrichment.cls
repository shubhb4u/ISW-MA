public class ISW_StripeWebhookEnrichment implements Queueable, Database.AllowsCallouts {
    
    private static final String STRIPE_SECRET_KEY = 'sk_test_51S8oRrENyT9uFAC843LRosAOah9Vib9kFGBkUvynSrEir0kb9I1GMZvrUVODNW4lavKRmzRZfcjc8jEKdO6n3Fgb00JzzZkOXS';
    
    private String sessionId;
    private String paymentIntentId;
    private String setupIntentId;
    
    public ISW_StripeWebhookEnrichment(String sessionId, String paymentIntentId, String setupIntentId) {
        this.sessionId = sessionId;
        this.paymentIntentId = paymentIntentId;
        this.setupIntentId = setupIntentId;
    }
    
    public void execute(QueueableContext context) {
        
        try {
            // Query the master record
            List<ISW_Order_Payment_Summary__c> logs = [
                SELECT Id, ISW_Payment_Method_ID__c, ISW_Stripe_Customer_ID__c,
                       ISW_Payment_Status__c, ISW_Payment_Method_Type__c,
                       ISW_Quote__c, ISW_Cart_ID__c, ISW_Stripe_Charge_ID__c,
                       ISW_Receipt_Url__c, ISW_Card_Last_Four__c, ISW_Card_Brand__c,
                       ISW_Card_Exp_Month__c, ISW_Card_Exp_Year__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Stripe_Session_Id__c = :sessionId
                LIMIT 1
            ];
            
            if (logs.isEmpty()) {
                return;
            }
            
            ISW_Order_Payment_Summary__c log = logs[0];
            Boolean needsUpdate = false;
            Boolean wasAlreadySucceeded = (log.ISW_Payment_Status__c == 'Succeeded');
            
            // Fetch Payment Intent details
            if (String.isNotBlank(paymentIntentId)) {
                Map<String, Object> piData = fetchPaymentIntent(paymentIntentId);
                if (piData != null) {
                    needsUpdate = enrichFromPaymentIntent(log, piData, wasAlreadySucceeded) || needsUpdate;
                }
            }
            
            // Fetch Setup Intent details
            if (String.isNotBlank(setupIntentId)) {
                Map<String, Object> siData = fetchSetupIntent(setupIntentId);
                if (siData != null) {
                    needsUpdate = enrichFromSetupIntent(log, siData) || needsUpdate;
                }
            }
            
            // Update if changes were made
            if (needsUpdate) {
                log.ISW_Last_WebHook_Event__c = 'API enrichment';
                log.ISW_Webhook_Processed_Date__c = System.now();
                update log;
            }
            
        } catch (Exception e) {
            String recordIds = 'SessionId: ' + sessionId;
            if (String.isNotBlank(paymentIntentId)) {
                recordIds += ' | PaymentIntentId: ' + paymentIntentId;
            }
            if (String.isNotBlank(setupIntentId)) {
                recordIds += ' | SetupIntentId: ' + setupIntentId;
            }
            
            createErrorLog(
                'ISW_StripeWebhookEnrichment.execute',
                'ISW_Order_Payment_Summary__c',
                recordIds,
                e
            );
        }
    }
    
    // ============================================================================
    // STRIPE API CALLS
    // ============================================================================
    private Map<String, Object> fetchPaymentIntent(String paymentIntentId) {
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://api.stripe.com/v1/payment_intents/' + paymentIntentId + '?expand[]=latest_charge');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + STRIPE_SECRET_KEY);
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            if (res.getStatusCode() == 200) {
                return (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            } else {
                // Log API error
                Exception apiException = new CalloutException('Stripe API returned status ' + res.getStatusCode());
                createErrorLog(
                    'ISW_StripeWebhookEnrichment.fetchPaymentIntent',
                    'Stripe_API',
                    'PaymentIntentId: ' + paymentIntentId + ' | Status: ' + res.getStatusCode() + ' | Response: ' + res.getBody(),
                    apiException
                );
                return null;
            }
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebhookEnrichment.fetchPaymentIntent',
                'Stripe_API',
                'PaymentIntentId: ' + paymentIntentId,
                e
            );
            return null;
        }
    }
    
    private Map<String, Object> fetchSetupIntent(String setupIntentId) {
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://api.stripe.com/v1/setup_intents/' + setupIntentId);
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + STRIPE_SECRET_KEY);
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            if (res.getStatusCode() == 200) {
                return (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            } else {
                // Log API error
                Exception apiException = new CalloutException('Stripe API returned status ' + res.getStatusCode());
                createErrorLog(
                    'ISW_StripeWebhookEnrichment.fetchSetupIntent',
                    'Stripe_API',
                    'SetupIntentId: ' + setupIntentId + ' | Status: ' + res.getStatusCode() + ' | Response: ' + res.getBody(),
                    apiException
                );
                return null;
            }
        } catch (Exception e) {
            createErrorLog(
                'ISW_StripeWebhookEnrichment.fetchSetupIntent',
                'Stripe_API',
                'SetupIntentId: ' + setupIntentId,
                e
            );
            return null;
        }
    }
    
    // ============================================================================
    // ENRICHMENT FROM FETCHED DATA
    // ============================================================================
    private Boolean enrichFromPaymentIntent(ISW_Order_Payment_Summary__c log, 
                                            Map<String, Object> piData, 
                                            Boolean wasAlreadySucceeded) {
        Boolean needsUpdate = false;
        
        String paymentMethodId = (String) piData.get('payment_method');
        String customerId = (String) piData.get('customer');
        
        // Update payment method
        if (String.isBlank(log.ISW_Payment_Method_ID__c) && String.isNotBlank(paymentMethodId)) {
            log.ISW_Payment_Method_ID__c = paymentMethodId;
            needsUpdate = true;
        }
        
        // Update customer
        if (String.isBlank(log.ISW_Stripe_Customer_ID__c) && String.isNotBlank(customerId)) {
            log.ISW_Stripe_Customer_ID__c = customerId;
            needsUpdate = true;
        }
        
        // Update status
        if (!wasAlreadySucceeded && piData.get('status') == 'succeeded') {
            log.ISW_Payment_Status__c = 'Succeeded';
            needsUpdate = true;
        }
        
        // Get charge details from expanded latest_charge
        if (piData.containsKey('latest_charge') && piData.get('latest_charge') != null) {
            Map<String, Object> charge = (Map<String, Object>) piData.get('latest_charge');
            needsUpdate = enrichFromCharge(log, charge) || needsUpdate;
        }
        
        // Publish event for ACH
        Boolean isACH = (log.ISW_Payment_Method_Type__c == 'us_bank_account');
        if (isACH && !wasAlreadySucceeded && piData.get('status') == 'succeeded' && String.isNotBlank(log.ISW_Quote__c)) {
            publishOrderActivationEvent(log.ISW_Quote__c, log.ISW_Cart_ID__c, log.Id);
        }
        
        return needsUpdate;
    }
    
    private Boolean enrichFromSetupIntent(ISW_Order_Payment_Summary__c log, Map<String, Object> siData) {
        Boolean needsUpdate = false;
        
        String paymentMethodId = (String) siData.get('payment_method');
        String customerId = (String) siData.get('customer');
        
        if (String.isBlank(log.ISW_Payment_Method_ID__c) && String.isNotBlank(paymentMethodId)) {
            log.ISW_Payment_Method_ID__c = paymentMethodId;
            needsUpdate = true;
        }
        
        if (String.isBlank(log.ISW_Stripe_Customer_ID__c) && String.isNotBlank(customerId)) {
            log.ISW_Stripe_Customer_ID__c = customerId;
            needsUpdate = true;
        }
        
        return needsUpdate;
    }
    
    private Boolean enrichFromCharge(ISW_Order_Payment_Summary__c log, Map<String, Object> chargeData) {
        Boolean needsUpdate = false;
        
        String chargeId = (String) chargeData.get('id');
        String receiptUrl = (String) chargeData.get('receipt_url');
        
        
        if (String.isBlank(log.ISW_Stripe_Charge_ID__c) && String.isNotBlank(chargeId)) {
            log.ISW_Stripe_Charge_ID__c = chargeId;
            needsUpdate = true;
        }
        
        if (String.isBlank(log.ISW_Receipt_Url__c) && String.isNotBlank(receiptUrl)) {
            log.ISW_Receipt_Url__c = receiptUrl;
            needsUpdate = true;
        }
        
        // Extract card/bank details
        if (chargeData.containsKey('payment_method_details')) {
            Map<String, Object> pmDetails = (Map<String, Object>) chargeData.get('payment_method_details');
            String type = (String) pmDetails.get('type');
            
            if (type == 'card') {
                Map<String, Object> card = (Map<String, Object>) pmDetails.get('card');
                if (card != null && String.isBlank(log.ISW_Card_Last_Four__c)) {
                    log.ISW_Card_Last_Four__c = (String) card.get('last4');
                    log.ISW_Card_Brand__c = (String) card.get('brand');
                    log.ISW_Card_Exp_Month__c = card.get('exp_month') != null ? Double.valueOf(card.get('exp_month')) : null;
                    log.ISW_Card_Exp_Year__c = card.get('exp_year') != null ? Double.valueOf(card.get('exp_year')) : null;
                    needsUpdate = true;
                }
            } else if (type == 'us_bank_account') {
                Map<String, Object> bankAccount = (Map<String, Object>) pmDetails.get('us_bank_account');
                if (bankAccount != null && String.isBlank(log.ISW_Card_Last_Four__c)) {
                    log.ISW_Card_Last_Four__c = (String) bankAccount.get('last4');
                    log.ISW_Card_Brand__c = (String) bankAccount.get('bank_name');
                    needsUpdate = true;
                }
            }
        }
        
        return needsUpdate;
    }
    
    private void publishOrderActivationEvent(String quoteId, String cartId, Id paymentLogId) {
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
                'ISW_StripeWebhookEnrichment.publishOrderActivationEvent',
                'ISW_Stripe_Payment_Event__e',
                'QuoteId: ' + quoteId + ' | CartId: ' + cartId + ' | PaymentLogId: ' + paymentLogId,
                e
            );
        }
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