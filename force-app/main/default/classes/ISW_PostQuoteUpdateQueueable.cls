public without sharing class ISW_PostQuoteUpdateQueueable implements Queueable {
    private List<SBQQ__Quote__c> quoteList;
    private Set<Id> cartIds;
    private Integer retryCount;
    private static final Integer MAX_RETRIES = 3;
    
    // Constructor for initial call
    public ISW_PostQuoteUpdateQueueable(List<SBQQ__Quote__c> quotes, Set<Id> carts) {
        this(quotes, carts, 0);
    }
    
    // Private constructor for retries
    private ISW_PostQuoteUpdateQueueable(List<SBQQ__Quote__c> quotes, Set<Id> carts, Integer retry) {
        this.quoteList = quotes;
        this.cartIds = carts;
        this.retryCount = retry;
    }
    
    public void execute(QueueableContext context) {
        if(quoteList == null || quoteList.isEmpty()) {
            return;
        }
        
        System.debug('=== Post-Quote Update Processing (Attempt ' + (retryCount + 1) + ') ===');
        
        // STEP 1: Try to update OpportunityLineItems
        Boolean oppLineItemsUpdated = updateOpplineItems(quoteList);
        
        // If OppLineItems not found and retries remaining, re-enqueue
        if(!oppLineItemsUpdated && retryCount < MAX_RETRIES) {
            System.debug('OpportunityLineItems not ready yet. Re-queuing... (Retry ' + (retryCount + 1) + ')');
            System.enqueueJob(new ISW_PostQuoteUpdateQueueable(quoteList, cartIds, retryCount + 1));
            return;
        }
        
        // STEP 2: Sync pricebook to opportunity
        syncPricebookToOpportunity(quoteList);
        
        // STEP 3: Update opportunity stage to Closed Won
        opportunityStageToUpdate(quoteList);
        
        // STEP 4: Update order status
        List<Order> updatedOrders = updateOrderStatus(quoteList);
        
        // STEP 5: Update contracted status
        if(updatedOrders != null && !updatedOrders.isEmpty()) {
            updateContractedStatus(updatedOrders);
        }
        
        // STEP 6: Close carts
        if(cartIds != null && !cartIds.isEmpty()) {
            updateCartStatus(cartIds);
        }
        
        System.debug('=== Post-Quote Update Processing Complete ===');
    }
    
    private Boolean updateOpplineItems(List<SBQQ__Quote__c> quoteList) {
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
    
    private void syncPricebookToOpportunity(List<SBQQ__Quote__c> quoteList) {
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
    
    private void opportunityStageToUpdate(List<SBQQ__Quote__c> quoteList) {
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
    
    private List<Order> updateOrderStatus(List<SBQQ__Quote__c> quoteList) {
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
    
    private void updateContractedStatus(List<Order> orderList) {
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
    
    private void updateCartStatus(Set<Id> cartIds) {
        List<WebCart> cartList = [SELECT Id FROM WebCart WHERE Id IN :cartIds];
        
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