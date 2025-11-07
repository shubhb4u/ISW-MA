public without sharing class ISW_OrderWebHookEventHandler {

    public static void handleEvents(List<ISW_Stripe_Payment_Event__e> events) {
        if (events == null || events.isEmpty()) {
            System.debug('No platform events to process');
            return;
        }

        System.debug('Processing ' + events.size() + ' platform events');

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

        // Check payment status before closing cart
        // Only close carts with confirmed payments (not ACH pending)
        if (!cartIds.isEmpty()) {
            List<ISW_Order_Payment_Summary__c> paymentLogs = [
                SELECT Id, ISW_Cart_ID__c, ISW_Payment_Status__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Cart_ID__c IN :cartIds
                AND (ISW_Payment_Status__c = 'Succeeded' 
                     OR ISW_Payment_Status__c = 'Processing')
            ];
            
            Set<Id> confirmedCartIds = new Set<Id>();
            for (ISW_Order_Payment_Summary__c log : paymentLogs) {
                confirmedCartIds.add(log.ISW_Cart_ID__c);
                System.debug('✅ Cart ' + log.ISW_Cart_ID__c + ' has confirmed payment: ' + log.ISW_Payment_Status__c);
            }
            
            if (!confirmedCartIds.isEmpty()) {
                System.debug('Closing ' + confirmedCartIds.size() + ' carts with confirmed payments');
                System.enqueueJob(new ISW_closeCartQueueable(confirmedCartIds));
            } else {
                System.debug('⏳ No carts to close - all payments still pending');
            }
        }

        // Step 1: Update quotes to primary
        List<SBQQ__Quote__c> updatedQuotes = updateQuotes(quoteIds);

        if (!updatedQuotes.isEmpty()) {

            // Step 2: Sync pricebook to opportunity
            syncPricebookToOpportunity(updatedQuotes);

            // Step 3: Update opportunity stage to Closed Won
            opportunityStageToUpdate(updatedQuotes);

            // Step 4: Activate orders and update Bill_Now_New__c
            List<Order> activatedOrders = updateOrders(updatedQuotes);
            
            // Step 5: Link payment logs to orders
            if (activatedOrders != null && !activatedOrders.isEmpty()) {
                linkPaymentLogsToOrders(activatedOrders, quoteIds);
            }
            
            System.debug('Completed post-quote processing for ' + updatedQuotes.size() + ' quotes');
        }
    }

    public static List<SBQQ__Quote__c> updateQuotes(Set<String> quoteIds) {
        List<SBQQ__Quote__c> quoteListToUpdate = new List<SBQQ__Quote__c>();
        if (quoteIds.isEmpty()) return quoteListToUpdate;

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
                System.debug('Updated ' + quoteListToUpdate.size() + ' quotes to primary');
            }
        } catch (Exception e) {
            System.debug('Error updating quotes: ' + e.getMessage());
        }
        return quoteListToUpdate;
    }

    private static void syncPricebookToOpportunity(List<SBQQ__Quote__c> quoteList) {
        List<Opportunity> oppsToUpdate = new List<Opportunity>();
        for (SBQQ__Quote__c quote : quoteList) {
            if (quote.SBQQ__Opportunity2__c != null && quote.SBQQ__PriceBook__c != null) {
                oppsToUpdate.add(new Opportunity(
                    Id = quote.SBQQ__Opportunity2__c,
                    Pricebook2Id = quote.SBQQ__PriceBook__c
                ));
            }
        }
        if (!oppsToUpdate.isEmpty()) {
            try {
                update oppsToUpdate;
                System.debug('Synced pricebook to ' + oppsToUpdate.size() + ' opportunities');
            } catch (Exception e) {
                System.debug('Error syncing pricebook: ' + e.getMessage());
            }
        }
    }

    private static void opportunityStageToUpdate(List<SBQQ__Quote__c> quoteList) {
        Set<Id> oppIds = new Set<Id>();
        for (SBQQ__Quote__c quote : quoteList) {
            if (quote.SBQQ__Opportunity2__c != null) oppIds.add(quote.SBQQ__Opportunity2__c);
        }
        if (oppIds.isEmpty()) return;

        List<Opportunity> oppsToUpdate = [
            SELECT Id FROM Opportunity WHERE Id IN :oppIds
        ];

        for (Opportunity opp : oppsToUpdate) {
            opp.StageName = 'Closed Won';
            opp.Win_Loss_Reason__c = 'E-commerce Web Order';
            opp.Win_Loss_Sub_Reason__c = 'N/A';
        }

        try {
            update oppsToUpdate;
            System.debug('Updated ' + oppsToUpdate.size() + ' opportunities to Closed Won');
        } catch (Exception e) {
            System.debug('Error updating opportunity stage: ' + e.getMessage());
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

        if (orders.isEmpty()) return null;

        // Step 1: Activate orders
        for (Order o : orders) {
            o.Status = 'Activated';
        }
        try {
            update orders;
            System.debug('Activated ' + orders.size() + ' orders');
        } catch (Exception e) {
            System.debug('Error activating orders: ' + e.getMessage());
            return null;
        }

        // Step 2: Update blng__BillNow__c for orders with TotalAmount > 0
        List<Order> updatedOrders = [
            SELECT Id, blng__BillNow__c FROM Order WHERE Id IN :orders AND TotalAmount > 0
        ];

        for (Order o : updatedOrders) {
            o.blng__BillNow__c = true;
        }

        try {
            update updatedOrders;
            System.debug('Updated blng__BillNow__c for ' + updatedOrders.size() + ' orders');
        } catch (Exception e) {
            System.debug('Error updating blng__BillNow__c: ' + e.getMessage());
        }

        return orders;
    }

    // Link payment logs to orders after orders are created
    private static void linkPaymentLogsToOrders(List<Order> orders, Set<String> quoteIds) {
        System.debug('🔗 Linking payment logs to orders');
        
        try {
            // Build map of Quote ID → Order ID
            Map<Id, Id> quoteToOrderMap = new Map<Id, Id>();
            for (Order o : orders) {
                if (o.SBQQ__Quote__c != null) {
                    quoteToOrderMap.put(o.SBQQ__Quote__c, o.Id);
                }
            }
            
            System.debug('Quote to Order mapping: ' + quoteToOrderMap.size() + ' entries');
            
            // Query payment logs that need to be linked (have quoteId but no Order)
            List<ISW_Order_Payment_Summary__c> paymentLogsToUpdate = [
                SELECT Id, ISW_Quote__c, ISW_Order__c, ISW_Stripe_Session_Id__c
                FROM ISW_Order_Payment_Summary__c
                WHERE ISW_Quote__c IN :quoteIds
                AND ISW_Order__c = null
            ];
            
            System.debug('Found ' + paymentLogsToUpdate.size() + ' payment logs to link');
            
            // Link payment logs to their orders
            for (ISW_Order_Payment_Summary__c log : paymentLogsToUpdate) {
                if (quoteToOrderMap.containsKey(log.ISW_Quote__c)) {
                    Id orderId = quoteToOrderMap.get(log.ISW_Quote__c);
                    log.ISW_Order__c = orderId;
                    System.debug('  → Linking payment log ' + log.ISW_Stripe_Session_Id__c + ' to Order ' + orderId);
                }
            }
            
            // Update payment logs with Order IDs
            if (!paymentLogsToUpdate.isEmpty()) {
                update paymentLogsToUpdate;
                System.debug('✅ Successfully linked ' + paymentLogsToUpdate.size() + ' payment logs to orders');
            } else {
                System.debug('ℹ️ No payment logs found to link (this might be normal for non-Stripe orders)');
            }
            
        } catch (Exception e) {
            System.debug('❌ Error linking payment logs to orders: ' + e.getMessage());
            System.debug('Stack: ' + e.getStackTraceString());
            // Don't throw - we don't want to break order activation if payment log linking fails
        }
    }
}