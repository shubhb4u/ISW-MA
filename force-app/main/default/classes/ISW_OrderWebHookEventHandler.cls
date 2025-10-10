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
            if (event.ISW_Cart_Id__c != null) {
                cartIds.add(event.ISW_Cart_Id__c);
            }
        }

        // Update quotes to primary
        List<SBQQ__Quote__c> updatedQuotes = updateQuotes(quoteIds);
       
        // Process all remaining operations synchronously
        if (!updatedQuotes.isEmpty()) {
            // Update OpportunityLineItems
            // updateOpplineItems(updatedQuotes);
            
            // Sync pricebook to opportunity
            syncPricebookToOpportunity(updatedQuotes);
            
            // Update opportunity stage to Closed Won
            opportunityStageToUpdate(updatedQuotes);
            
            // Update order status
            List<Order> updatedOrders = updateOrderStatus(updatedQuotes);
            
            // Update contracted status
            if (updatedOrders != null && !updatedOrders.isEmpty()) {
                updateContractedStatus(updatedOrders);
            }
            
            // Close carts
            if (cartIds != null && !cartIds.isEmpty()) {
                updateCartStatus(cartIds);
            }
            
            System.debug('Completed post-quote processing for ' + updatedQuotes.size() + ' quotes');
        }
    }

    public static List<SBQQ__Quote__c> updateQuotes(Set<String> quoteIds){
        List<SBQQ__Quote__c> quoteListToUpdate = new List<SBQQ__Quote__c>();
        
        if (quoteIds.isEmpty()) {
            return quoteListToUpdate;
        }

        try {
            List<SBQQ__Quote__c> quoteList = [
                SELECT Id, SBQQ__Primary__c, SBQQ__Ordered__c, SBQQ__Opportunity2__c, 
                       SBQQ__PriceBook__c, SBQQ__Status__c, ApprovalStatus__c 
                FROM SBQQ__Quote__c 
                WHERE Id IN :quoteIds
            ];
            
            System.debug('Found ' + quoteList.size() + ' quotes to update');

            for(SBQQ__Quote__c quote : quoteList){
                quote.SBQQ__Primary__c = true;
                quoteListToUpdate.add(quote);
            }

            if(!quoteListToUpdate.isEmpty()){
                update quoteListToUpdate;
                System.debug('Successfully updated ' + quoteListToUpdate.size() + ' quotes');
                return quoteListToUpdate;
            }
        } catch (Exception e) {
            System.debug('Error updating quotes: ' + e.getMessage());
        }
        
        return quoteListToUpdate;
    }

    private static Boolean updateOpplineItems(List<SBQQ__Quote__c> quoteList) {
        Set<Id> oppIds = new Set<Id>();
        for(SBQQ__Quote__c quote : quoteList) {
            if(quote.SBQQ__Opportunity2__c != null) {
                oppIds.add(quote.SBQQ__Opportunity2__c);
            }
        }
        
        if(oppIds.isEmpty()) {
            return true; // No opps to process
        }
        
        List<OpportunityLineItem> oliList = [
            SELECT Id, Start_Date__c, End_Date__c, OpportunityId 
            FROM OpportunityLineItem 
            WHERE OpportunityId IN :oppIds
        ];
        
        System.debug('Found ' + oliList.size() + ' OpportunityLineItems');
        
        if(oliList.isEmpty()) {
            return false; // Signal retry needed
        }
        
        for(OpportunityLineItem oli : oliList) {
            oli.Start_Date__c = System.today();
            oli.End_Date__c = System.today().addMonths(12).addDays(-1);
        }
        
        try {
            update oliList;
            System.debug('Successfully updated ' + oliList.size() + ' OpportunityLineItem dates');
            return true;
        } catch(Exception e) {
            System.debug('ERROR updating OpportunityLineItems: ' + e.getMessage());
            return false;
        }
    }
    
    private static void syncPricebookToOpportunity(List<SBQQ__Quote__c> quoteList) {
        List<Opportunity> oppsToUpdate = new List<Opportunity>();
        
        for(SBQQ__Quote__c quote : quoteList) {
            if(quote.SBQQ__Opportunity2__c != null && quote.SBQQ__PriceBook__c != null) {
                oppsToUpdate.add(new Opportunity(
                    Id = quote.SBQQ__Opportunity2__c,
                    Pricebook2Id = quote.SBQQ__PriceBook__c
                ));
            }
        }
        
        if(!oppsToUpdate.isEmpty()) {
            try {
                update oppsToUpdate;
                System.debug('Synced pricebook to ' + oppsToUpdate.size() + ' opportunities');
            } catch(Exception e) {
                System.debug('ERROR syncing pricebook: ' + e.getMessage());
            }
        }
    }
    
    private static void opportunityStageToUpdate(List<SBQQ__Quote__c> quoteList) {
        Set<Id> oppIds = new Set<Id>();
        for(SBQQ__Quote__c quote : quoteList) {
            if(quote.SBQQ__Opportunity2__c != null) {
                oppIds.add(quote.SBQQ__Opportunity2__c);
            }
        }
        
        if(oppIds.isEmpty()) {
            return;
        }
        
        List<Opportunity> oppList = [SELECT Id FROM Opportunity WHERE Id IN :oppIds];
        List<Opportunity> oppsToUpdate = new List<Opportunity>();
        
        for(Opportunity opp : oppList) {
            opp.Win_Loss_Reason__c = 'E-commerce Web Order';
            opp.Win_Loss_Sub_Reason__c = 'N/A';
            opp.StageName = 'Closed Won';
            oppsToUpdate.add(opp);
        }
        
        if(!oppsToUpdate.isEmpty()) {
            try {
                update oppsToUpdate;
                System.debug('Updated ' + oppsToUpdate.size() + ' opportunities to Closed Won');
            } catch(Exception e) {
                System.debug('ERROR updating opportunity stage: ' + e.getMessage());
            }
        }
    }
    
    private static List<Order> updateOrderStatus(List<SBQQ__Quote__c> quoteList) {
        List<Id> quoteIds = new List<Id>();
        for(SBQQ__Quote__c quote : quoteList) {
            quoteIds.add(quote.Id);
        }
        
        List<Order> orderList = [
            SELECT Id, Status, SBQQ__Contracted__c, SBQQ__Quote__c 
            FROM Order 
            WHERE SBQQ__Quote__c IN :quoteIds
        ];
        
        System.debug('Found ' + orderList.size() + ' orders to activate');
        
        if(orderList.isEmpty()) {
            return null;
        }
        
        for(Order order : orderList) {
            order.Status = 'Activated';
        }
        
        try {
            update orderList;
            System.debug('Activated ' + orderList.size() + ' orders');
            return orderList;
        } catch(Exception e) {
            System.debug('ERROR activating orders: ' + e.getMessage());
            return null;
        }
    }
    
    private static void updateContractedStatus(List<Order> orderList) {
        for(Order order : orderList) {
            order.SBQQ__Contracted__c = true;
        }
        
        try {
            update orderList;
            System.debug('Updated contracted status for ' + orderList.size() + ' orders');
        } catch(Exception e) {
            System.debug('ERROR updating contracted status: ' + e.getMessage());
        }
    }
    
    private static void updateCartStatus(Set<Id> cartIds) {
        List<WebCart> cartList = [SELECT Id, status FROM WebCart WHERE Id IN :cartIds];
        
        for(WebCart cart : cartList) {
            cart.Status = 'Closed';
        }
        
        try {
            update cartList;
            System.debug('Closed ' + cartList.size() + ' carts');
        } catch(Exception e) {
            System.debug('ERROR closing carts: ' + e.getMessage());
        }
    }

}