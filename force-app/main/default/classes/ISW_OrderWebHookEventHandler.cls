public without sharing class ISW_OrderWebHookEventHandler {

    public static void handleEvents(List<ISW_Stripe_Payment_Event__e> events) {
        
        if (events == null || events.isEmpty()) {
            System.debug('⚠️ No platform events to process');
            return;
        }

        Set<String> quoteIds = new Set<String>();
        Set<Id> cartIds = new Set<Id>();

        for (ISW_Stripe_Payment_Event__e event : events) {
            if (String.isNotBlank(event.Quote_Id__c)) {
                quoteIds.add(event.Quote_Id__c);
            }
            if (String.isNotBlank(event.ISW_Cart_Id__c)) {
                cartIds.add(event.ISW_Cart_Id__c);
            }
        }
        
        // ✅ Track success for cart closing decision
        Boolean orderProcessingSucceeded = false;
        
        // Step 1: Update quotes to primary
        List<SBQQ__Quote__c> updatedQuotes = updateQuotes(quoteIds);

        if (!updatedQuotes.isEmpty()) {

            // Step 2: Sync pricebook to opportunity
            syncPricebookToOpportunity(updatedQuotes);

            // Step 3: Update opportunity stage to Closed Won
            opportunityStageToUpdate(updatedQuotes);

            // Step 4: Activate orders and update Bill_Now_New__c
            List<Order> activatedOrders = updateOrders(updatedQuotes);
            
            if (activatedOrders != null && !activatedOrders.isEmpty()) {
                orderProcessingSucceeded = true; 
                
                // Step 5: Link payment logs to orders
                linkPaymentLogsToOrders(activatedOrders, quoteIds);
            } else {
                System.debug('⚠️ No orders to activate');
            }
            
        } else {
            System.debug('⚠️ No quotes were updated - skipping downstream processing');
        }
        
        // ════════════════════════════════════════════════════════════════════════
        // ✅✅✅ CART CLOSING - ONLY IF ORDER PROCESSING SUCCEEDED ✅✅✅
        // ════════════════════════════════════════════════════════════════════════
        if (orderProcessingSucceeded && !cartIds.isEmpty()) {
            
            try {
                List<ISW_Order_Payment_Summary__c> paymentLogs = [
                    SELECT Id, ISW_Cart_ID__c, ISW_Payment_Status__c
                    FROM ISW_Order_Payment_Summary__c
                    WHERE ISW_Cart_ID__c IN :cartIds
                    AND (ISW_Payment_Status__c = 'Succeeded' OR ISW_Payment_Status__c = 'Processing')
                ];
                
                System.debug('💳 Found ' + paymentLogs.size() + ' confirmed payment(s)');
                
                Set<Id> confirmedCartIds = new Set<Id>();
                for (ISW_Order_Payment_Summary__c log : paymentLogs) {
                    confirmedCartIds.add(log.ISW_Cart_ID__c);
                }
                
                if (!confirmedCartIds.isEmpty()) {
                    System.enqueueJob(new ISW_closeCartQueueable(confirmedCartIds));
                } else {
                    System.debug('⏳ No carts to close - payments still pending');
                }
                
            } catch (Exception e) {
                System.debug('❌ Error in cart closing logic: ' + e.getMessage());
                createErrorLog(
                    'ISW_OrderWebHookEventHandler.handleEvents - Cart Closing',
                    'WebCart',
                    String.join(new List<Id>(cartIds), ','),
                    e
                );
            }
        } else {
            if (!orderProcessingSucceeded) {
                System.debug('⚠️ Skipping cart closure - order processing did not complete successfully');
            } else if (cartIds.isEmpty()) {
                System.debug('ℹ️ No cart IDs to process');
            }
        }
        
    }

    public static List<SBQQ__Quote__c> updateQuotes(Set<String> quoteIds) {
        System.debug('  → updateQuotes called with ' + quoteIds.size() + ' quote ID(s)');
        
        List<SBQQ__Quote__c> quoteListToUpdate = new List<SBQQ__Quote__c>();
        if (quoteIds.isEmpty()) {
            System.debug('  ⚠️ No quote IDs to process');
            return quoteListToUpdate;
        }

        try {
            List<SBQQ__Quote__c> quoteList = [
                SELECT Id, SBQQ__Primary__c, SBQQ__Opportunity2__c, SBQQ__PriceBook__c 
                FROM SBQQ__Quote__c 
                WHERE Id IN :quoteIds
            ];
            

            for (SBQQ__Quote__c quote : quoteList) {
                quote.SBQQ__Primary__c = true;
                quoteListToUpdate.add(quote);
            }

            if (!quoteListToUpdate.isEmpty()) {
                update quoteListToUpdate;
            }
        } catch (Exception e) {
            System.debug('  ❌ Error updating quotes: ' + e.getMessage());
            createErrorLog(
                'ISW_OrderWebHookEventHandler.updateQuotes',
                'SBQQ__Quote__c',
                String.join(new List<String>(quoteIds), ','),
                e
            );
        }
        return quoteListToUpdate;
    }

    private static void syncPricebookToOpportunity(List<SBQQ__Quote__c> quoteList) {
        List<Opportunity> oppsToUpdate = new List<Opportunity>();
        Set<Id> oppIds = new Set<Id>();
        
        for (SBQQ__Quote__c quote : quoteList) {
            if (quote.SBQQ__Opportunity2__c != null && quote.SBQQ__PriceBook__c != null) {
                oppsToUpdate.add(new Opportunity(
                    Id = quote.SBQQ__Opportunity2__c,
                    Pricebook2Id = quote.SBQQ__PriceBook__c
                ));
                oppIds.add(quote.SBQQ__Opportunity2__c);
            }
        }
        
        
        if (!oppsToUpdate.isEmpty()) {
            try {
                update oppsToUpdate;
            } catch (Exception e) {
                System.debug('  ❌ Error syncing pricebook: ' + e.getMessage());
                createErrorLog(
                    'ISW_OrderWebHookEventHandler.syncPricebookToOpportunity',
                    'Opportunity',
                    String.join(new List<Id>(oppIds), ','),
                    e
                );
            }
        }
    }

    private static void opportunityStageToUpdate(List<SBQQ__Quote__c> quoteList) {
        
        Set<Id> oppIds = new Set<Id>();
        for (SBQQ__Quote__c quote : quoteList) {
            if (quote.SBQQ__Opportunity2__c != null) oppIds.add(quote.SBQQ__Opportunity2__c);
        }
        
        if (oppIds.isEmpty()) {
            System.debug('  ⚠️ No opportunity IDs to update');
            return;
        }
        
        try {
            List<Opportunity> oppsToUpdate = [
                SELECT Id FROM Opportunity WHERE Id IN :oppIds
            ];

            for (Opportunity opp : oppsToUpdate) {
                opp.StageName = 'Closed Won';
                opp.Win_Loss_Reason__c = 'E-commerce Web Order';
                opp.Win_Loss_Sub_Reason__c = 'N/A';
            }

            update oppsToUpdate;
        } catch (Exception e) {
            System.debug('  ❌ Error updating opportunity stage: ' + e.getMessage());
            createErrorLog(
                'ISW_OrderWebHookEventHandler.opportunityStageToUpdate',
                'Opportunity',
                String.join(new List<Id>(oppIds), ','),
                e
            );
        }
    }

    private static List<Order> updateOrders(List<SBQQ__Quote__c> quoteList) {
        
        List<Id> quoteIds = new List<Id>();
        for (SBQQ__Quote__c q : quoteList) quoteIds.add(q.Id);

        List<Order> orders = [
            SELECT Id, Status, blng__BillNow__c, Bill_Now_New__c, TotalAmount, SBQQ__Quote__c
            FROM Order 
            WHERE SBQQ__Quote__c IN :quoteIds
        ];

        if (orders.isEmpty()) {
            System.debug('  ⚠️ No orders found for quotes');
            return null;
        }

        Set<Id> orderIds = new Set<Id>();
        for (Order o : orders) orderIds.add(o.Id);

        // Step 1: Activate orders
        for (Order o : orders) {
            o.Status = 'Activated';
        }
        
        try {
            update orders;
        } catch (Exception e) {
            System.debug('  ❌ Error activating orders: ' + e.getMessage());
            createErrorLog(
                'ISW_OrderWebHookEventHandler.updateOrders - Activation',
                'Order',
                String.join(new List<Id>(orderIds), ','),
                e
            );
            return null;
        }

        // Step 2: Update blng__BillNow__c for orders with TotalAmount > 0
        try {
            List<Order> updatedOrders = [
                SELECT Id, blng__BillNow__c FROM Order WHERE Id IN :orders AND TotalAmount > 0
            ];

            for (Order o : updatedOrders) {
                o.blng__BillNow__c = true;
            }

            if (!updatedOrders.isEmpty()) {
                update updatedOrders;
            }
        } catch (Exception e) {
            System.debug('  ❌ Error updating blng__BillNow__c: ' + e.getMessage());
            createErrorLog(
                'ISW_OrderWebHookEventHandler.updateOrders - BillNow',
                'Order',
                String.join(new List<Id>(orderIds), ','),
                e
            );
        }

        return orders;
    }

    private static void linkPaymentLogsToOrders(List<Order> orders, Set<String> quoteIds) {
        
        Set<Id> paymentLogIds = new Set<Id>();
        
        try {
            Map<Id, Id> quoteToOrderMap = new Map<Id, Id>();
            for (Order o : orders) {
                if (o.SBQQ__Quote__c != null) {
                    quoteToOrderMap.put(o.SBQQ__Quote__c, o.Id);
                }
            }
            
            List<ISW_Order_Payment_Summary__c> paymentLogsToUpdate = [
                SELECT Id, ISW_Quote__c, ISW_Order__c, ISW_Stripe_Session_Id__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Quote__c IN :quoteIds
                AND ISW_Order__c = null
            ];
                        
            for (ISW_Order_Payment_Summary__c log : paymentLogsToUpdate) {
                paymentLogIds.add(log.Id);
            }
            
            for (ISW_Order_Payment_Summary__c log : paymentLogsToUpdate) {
                if (quoteToOrderMap.containsKey(log.ISW_Quote__c)) {
                    Id orderId = quoteToOrderMap.get(log.ISW_Quote__c);
                    log.ISW_Order__c = orderId;
                }
            }
            
            if (!paymentLogsToUpdate.isEmpty()) {
                update paymentLogsToUpdate;
            } else {
                System.debug('  ℹ️ No payment logs found to link');
            }
            
        } catch (Exception e) {
            System.debug('  ❌ Error linking payment logs: ' + e.getMessage());
            createErrorLog(
                'ISW_OrderWebHookEventHandler.linkPaymentLogsToOrders',
                'ISW_Order_Payment_Summary__c',
                String.join(new List<Id>(paymentLogIds), ','),
                e
            );
        }
    }

    /**
     * @description Creates an error log record in Apex_Job_Error__c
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
                        
        } catch (Exception logException) {
            System.debug('❌ Failed to create error log: ' + logException.getMessage());
        }
    }
}