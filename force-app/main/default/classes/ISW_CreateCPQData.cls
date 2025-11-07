public without sharing class ISW_CreateCPQData {
    
    public static Map<String, Map<String, Object>> productDataMap = new Map<String, Map<String, Object>>();
    private static Id priceBookId;
    private static Map<String, PricebookEntry> priceBookEntryMap;
    private static Map<Id, Product2> productMap;
    private static Id contactId;
    
    @AuraEnabled
    public static QuoteResponse createOpportunitiesAndQuotesFromCartData(String cartId){
        System.debug('=== START: createOpportunitiesAndQuotesFromCartData ===');
        System.debug('Input CartId: ' + cartId);

        if(cartId == null){
            System.debug('ERROR: Cart ID is null');
            throw new AuraHandledException('Cart ID is required');
        }
        
        Map<Id, WebCart> cartMap = new Map<Id, webCart>([SELECT Id, AccountId, account.Name, WebStoreId, GrandTotalAmount,currencyIsoCode, OwnerId,(select Id, Product2Id, Quantity,UnitAdjustedPrice, TotalPrice,NetUnitPrice, SalesPrice, Product2.SBQQ__SubscriptionType__c, Product2.SBQQ__SubscriptionPricing__c,Product2.SBQQ__PricingMethod__c, Product2.ProductLine__c, CurrencyIsoCode from CartItems) FROM WebCart WHERE Id = :cartId]);
        System.debug('Cart Query Result - Found ' + cartMap.size() + ' cart(s)');

        if(cartMap.isEmpty()){
            System.debug('ERROR: Cart not found for ID: ' + cartId);
            QuoteResponse errorResponse = new QuoteResponse();
            errorResponse.success = false;
            errorResponse.message = 'Cart not found';
            return errorResponse;
        }

        WebCart cart = cartMap.get(cartId);
        System.debug('Cart Details - AccountId: ' + cart.AccountId + ', GrandTotal: ' + cart.GrandTotalAmount);

        if(cart.CartItems == null || cart.CartItems.isEmpty()){
            System.debug('ERROR: Cart is empty - No cart items found');
            QuoteResponse errorResponse = new QuoteResponse();
            errorResponse.success = false;
            errorResponse.message = 'Cart is empty';
            return errorResponse;
        }

        System.debug('Cart Items Count: ' + cart.CartItems.size());

        Set<Id> productIdsInCart = new Set<Id>();
        for(CartItem ct: cart.cartItems){
            if(ct.Product2Id != null){
                productIdsInCart.add(ct.Product2Id);
            }
        }
        System.debug('Unique Product IDs in Cart: ' + productIdsInCart.size());

        String productLineForOpportunity = getProductLineForOpportunity(cart.cartItems);
        System.debug('Determined Product Line: ' + productLineForOpportunity);

        Account acc = [Select CurrencyIsoCode FROM Account WHERE Id = :cart.AccountId LIMIT 1];
        String AccountCurrencyIsoCode = acc.CurrencyIsoCode;
        System.debug('Account Currency: ' + AccountCurrencyIsoCode);
        
        if(String.isBlank(AccountCurrencyIsoCode)){
            System.debug('ERROR: Account currency is not set for Account: ' + cart.AccountId);
            QuoteResponse errorResponse = new QuoteResponse();
            errorResponse.success = false;
            errorResponse.message = 'Account currency is not set';
            return errorResponse;
        }

        priceBookEntryMap = setPriceBookEntryMap(AccountCurrencyIsoCode, productIdsInCart);
        productMap = setProductMap(productIdsInCart);
        contactId = setContact(cart.OwnerID, cart.AccountId);
        System.debug('contactId: ' + contactId);

        if(priceBookId == null){
            System.debug('ERROR: No pricebook found for currency: ' + AccountCurrencyIsoCode);
            QuoteResponse errorResponse = new QuoteResponse();
            errorResponse.success = false;
            errorResponse.message = 'No pricebook found for currency: ' + AccountCurrencyIsoCode;
            return errorResponse;
        }

        OpportunityCheckResult checkResult = verifyExistingOpportunityAndQuote(cartId);
        System.debug('Opportunity Check - Exists: ' + checkResult.exists + ', OppId: ' + checkResult.opportunityId + ', QuoteId: ' + checkResult.quoteId);

        if(checkResult.exists && checkResult.quoteId != null){
            System.debug('PATH A: Updating existing quote');
            return updateExistingQuote(checkResult, cartMap);
        } else if(checkResult.exists && checkResult.quoteId == null){
            System.debug('PATH B: Creating quote for existing opportunity');
            return createQuoteForExistingOpportunity(checkResult, cartMap);
        } else {
            System.debug('PATH C: Creating new opportunity and quote');
            return createNewOpportunityAndQuote(cartMap, productLineForOpportunity);
        }
    }

    public static OpportunityCheckResult verifyExistingOpportunityAndQuote(String cartId){
        System.debug('=== Checking for existing Opportunity and Quote ===');
        System.debug('CartId: ' + cartId);

        List<Opportunity> existingList = [
            SELECT Id, Name, ISW_Cart_Id__c,(SELECT Id, SBQQ__NetAmount__c, SBQQ__LineItemCount__c, Name FROM SBQQ__Quotes2__r  Order by lastModifiedDate desc LIMIT 1) FROM Opportunity WHERE ISW_Cart_Id__c = :cartId 
            AND StageName NOT IN ('Closed Won', 'Closed Lost')
            LIMIT 1
        ];
        
        System.debug('Existing Opportunities Found: ' + existingList.size());
        
        OpportunityCheckResult result = new OpportunityCheckResult();
        if(!existingList.isEmpty()){
            result.exists = true;
            result.opportunityId = existingList[0].Id;
            System.debug('Found Opportunity: ' + existingList[0].Id + ' - ' + existingList[0].Name);
            
            if(!existingList[0].SBQQ__Quotes2__r.isEmpty()) {
                result.quoteId = existingList[0].SBQQ__Quotes2__r[0].Id;
                System.debug('Found existing Draft Quote: ' + result.quoteId);
            } else {
                System.debug('No Draft Quote found for Opportunity');
            }
        } else {
            System.debug('No existing Opportunity found');
        }
        
        return result;
    }

    public static QuoteResponse createNewOpportunityAndQuote(Map<Id, WebCart> cartMap, String productLine){
        System.debug('=== START: createNewOpportunityAndQuote ===');
        QuoteResponse Response = new QuoteResponse();

        try{
            WebCart cart = cartMap.values()[0];
            System.debug('Creating new Opportunity for Account: ' + cart.AccountId);
            
            List<Opportunity> oppList = new List<Opportunity>();
            for(Id cartId : cartMap.keySet()){
                Opportunity opp = new Opportunity();
                opp.Name = ' B2B Ecomm Opportunity';
                opp.AccountId = cart.AccountId;
                opp.Invoice_Delivery__c = contactId;
                opp.StageName = 'Prospecting';
                opp.CloseDate = System.today().addDays(30);
                opp.ISW_Cart_Id__c = cart.Id;
                opp.Bill_To_Account__c = cart.AccountId;
                opp.Bill_To__c = setBillTo(cart.AccountId);
                opp.Ship_To__c = setBillTo(cart.AccountId);
                opp.Product_Line__c = productLine;
                opp.CurrencyIsoCode = cart.CurrencyIsoCode;
                opp.Primary_ERP_System1__c = 'a6scX000000uAIsQAM';//-----------Change this ___________
                oppList.add(opp);
            }
            
            if(!oppList.isEmpty()){
                System.debug('Inserting ' + oppList.size() + ' Opportunity record(s)');
                insert oppList;
                System.debug('Opportunity Created - ID: ' + oppList[0].Id);
            }

            // Use helper method to create quote
            SBQQ__Quote__c quote = createQuote(oppList[0].AccountId, oppList[0].Id, oppList[0].CurrencyIsoCode);

            System.debug('Creating Quote Lines for Quote: ' + quote.Id);
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(quote.Id, cart.CartItems);
            System.debug('Quote Lines Created: ' + quoteLineList.size());

            // Enable tax calculation after quote lines are created
            quote.AVA_SFCPQ__Quote_AutomateTaxCalculation__c = true;
            update quote;

            SBQQ__Quote__c createdQuote = [SELECT Id, Name, SBQQ__NetAmount__c, SBQQ__LineItemCount__c,
            ApprovalStatus__c, SBQQ__ExpirationDate__c , AVA_SFCPQ__SalesTaxAmount__c
            FROM SBQQ__Quote__c WHERE Id = :quote.Id];

            System.debug('Quote Summary - Name: ' + createdQuote.Name + ', NetAmount: ' + createdQuote.SBQQ__NetAmount__c + ', LineCount: ' + createdQuote.SBQQ__LineItemCount__c);

            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = createdQuote.Id;
            summary.quoteName = createdQuote.Name;
            summary.netAmount = createdQuote.SBQQ__NetAmount__c;
            // summary.lineItemCount = Integer.valueOf(createdQuote.SBQQ__LineItems__r[0].SBQQ__Quantity__c);
            summary.status = createdQuote.ApprovalStatus__c;
            summary.expirationDate = createdQuote.SBQQ__ExpirationDate__c;
            summary.totalTaxAmount = createdQuote.AVA_SFCPQ__SalesTaxAmount__c;
            summary.opportunityId = oppList[0].Id;

            Response.quoteSummary = summary;
            Response.success = true;
            Response.isExistingOpportunity = false;
            Response.message = 'Quote created successfully';
            
            System.debug('SUCCESS: Quote created successfully');

        }catch(Exception e){
            System.debug('ERROR in createNewOpportunityAndQuote: ' + e.getMessage());
            System.debug('Stack Trace: ' + e.getStackTraceString());
            Response.success = false;
            Response.message = e.getMessage();
        }

        System.debug('=== END: createNewOpportunityAndQuote ===');
        return Response;
    }

    public static QuoteResponse updateExistingQuote(OpportunityCheckResult checkResult, Map<Id, WebCart> cartMap){
        System.debug('=== START: updateExistingQuote ===');
        System.debug('QuoteId: ' + checkResult.quoteId + ', OpportunityId: ' + checkResult.opportunityId);
        
        QuoteResponse response = new QuoteResponse();
        
        try {
            WebCart cart = cartMap.values()[0];
            
            List<SBQQ__QuoteLine__c> existingLines = [
                SELECT Id 
                FROM SBQQ__QuoteLine__c 
                WHERE SBQQ__Quote__c = :checkResult.quoteId
            ];
            
            System.debug('Existing Quote Lines Found: ' + existingLines.size());
            
            if(!existingLines.isEmpty()) {
                System.debug('Deleting ' + existingLines.size() + ' existing quote line(s)');
                delete existingLines;
                System.debug('Quote lines deleted successfully');
            }
            
            System.debug('Creating new quote lines from cart items');
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(checkResult.quoteId, cart.CartItems);
            System.debug('New Quote Lines Created: ' + quoteLineList.size());
            
            SBQQ__Quote__c quoteToUpdate = new SBQQ__Quote__c(
                Id = checkResult.quoteId,
                SBQQ__ExpirationDate__c = Date.today().addDays(30),
                AVA_SFCPQ__Quote_AutomateTaxCalculation__c = true
            );
            System.debug('Updating quote expiration date and enabling tax calculation');
            update quoteToUpdate;
            
            SBQQ__Quote__c updatedQuote = [
                SELECT Id, Name, SBQQ__NetAmount__c, SBQQ__LineItemCount__c,ApprovalStatus__c, SBQQ__ExpirationDate__c, AVA_SFCPQ__SalesTaxAmount__c 
                FROM SBQQ__Quote__c 
                WHERE Id = :checkResult.quoteId
            ];
            
            System.debug('Updated Quote Summary - Name: ' + updatedQuote.Name + ', NetAmount: ' + updatedQuote.SBQQ__NetAmount__c + ', LineCount: ' + updatedQuote.SBQQ__LineItemCount__c);
            
            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = updatedQuote.Id;
            summary.quoteName = updatedQuote.Name;
            summary.netAmount = updatedQuote.SBQQ__NetAmount__c;
            // summary.lineItemCount = Integer.valueOf(updatedQuote.SBQQ__LineItems__r[0].SBQQ__Quantity__c);
            summary.status = updatedQuote.ApprovalStatus__c;
            summary.expirationDate = updatedQuote.SBQQ__ExpirationDate__c;
            summary.opportunityId = checkResult.opportunityId;
            summary.totalTaxAmount = updatedQuote.AVA_SFCPQ__SalesTaxAmount__c;
            
            response.quoteSummary = summary;
            response.success = true;
            response.isExistingOpportunity = true;
            response.message = 'Quote updated successfully';
            
            System.debug('SUCCESS: Quote updated successfully');
            
        } catch(Exception e) {
            System.debug('ERROR in updateExistingQuote: ' + e.getMessage());
            System.debug('Stack Trace: ' + e.getStackTraceString());
            response.success = false;
            response.message = e.getMessage();
        }
        
        System.debug('=== END: updateExistingQuote ===');
        return response;
    }

    public static QuoteResponse createQuoteForExistingOpportunity(OpportunityCheckResult checkResult, Map<Id, WebCart> cartMap){
        System.debug('=== START: createQuoteForExistingOpportunity ===');
        System.debug('OpportunityId: ' + checkResult.opportunityId);
        
        QuoteResponse response = new QuoteResponse();
        
        try {
            WebCart cart = cartMap.values()[0];
            
            // Query the existing opportunity to get its details
            Opportunity existingOpp = [
                SELECT Id, AccountId, CurrencyIsoCode, Bill_To_Account__c, Product_Line__c
                FROM Opportunity 
                WHERE Id = :checkResult.opportunityId 
                LIMIT 1
            ];
            
            System.debug('Creating new Quote for existing Opportunity - Account: ' + existingOpp.AccountId + ', Currency: ' + existingOpp.CurrencyIsoCode);
            
            // Use helper method to create quote
            SBQQ__Quote__c quote = createQuote(existingOpp.AccountId, existingOpp.Id, existingOpp.CurrencyIsoCode);
            
            System.debug('Creating Quote Lines');
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(quote.Id, cart.CartItems);
            System.debug('Quote Lines Created: ' + quoteLineList.size());

            // Enable tax calculation after quote lines are created
            quote.AVA_SFCPQ__Quote_AutomateTaxCalculation__c = true;
            update quote;

            SBQQ__Quote__c createdQuote = [
                SELECT Id, Name, SBQQ__NetAmount__c, AVA_SFCPQ__SalesTaxAmount__c,SBQQ__LineItemCount__c,ApprovalStatus__c, SBQQ__ExpirationDate__c, (select SBQQ__Quantity__c, SBQQ__Number__c from SBQQ__LineItems__r)
                FROM SBQQ__Quote__c
                WHERE Id = :quote.Id
            ];
            
            System.debug('Quote Summary - Name: ' + createdQuote.Name + ', NetAmount: ' + createdQuote.SBQQ__NetAmount__c + ', LineCount: ' + createdQuote.SBQQ__LineItemCount__c);
            
            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = createdQuote.Id;
            summary.quoteName = createdQuote.Name;
            summary.netAmount = createdQuote.SBQQ__NetAmount__c;
            // summary.lineItemCount = Integer.valueOf(createdQuote.SBQQ__LineItems__r[0].SBQQ__Quantity__c);
            summary.status = createdQuote.ApprovalStatus__c;
            summary.expirationDate = createdQuote.SBQQ__ExpirationDate__c;
            summary.opportunityId = checkResult.opportunityId;
            summary.totalTaxAmount = createdQuote.AVA_SFCPQ__SalesTaxAmount__c;
            
            response.quoteSummary = summary;
            response.success = true;
            response.isExistingOpportunity = true;
            response.message = 'Quote created for existing opportunity';
            
            System.debug('SUCCESS: Quote created for existing opportunity');
            
        } catch(Exception e) {
            System.debug('ERROR in createQuoteForExistingOpportunity: ' + e.getMessage());
            System.debug('Stack Trace: ' + e.getStackTraceString());
            response.success = false;
            response.message = e.getMessage();
        } 
        
        System.debug('=== END: createQuoteForExistingOpportunity ===');
        return response;
    }

    // NEW HELPER METHOD - Reusable quote creation
    private static SBQQ__Quote__c createQuote(Id accountId, Id opportunityId, String currencyCode) {
        System.debug('=== Creating Quote ===');
        System.debug('AccountId: ' + accountId + ', OpportunityId: ' + opportunityId + ', Currency: ' + currencyCode);
        
        Account acc = getAccountDetails(accountId);
    
        SBQQ__Quote__c quote = new SBQQ__Quote__c();
        quote.SBQQ__Account__c = accountId;
        quote.Bill_To_Account__c = accountId;
        quote.Bill_To_Address__c = acc.Primary_Bill_To__c;
        quote.Ship_To_Address__c = acc.Primary_Ship_To__c;
        if (!acc.Contacts.isEmpty()) {
            quote.SBQQ__PrimaryContact__c = acc.Contacts[0].Id;
        } else {
            System.debug('WARNING: No primary contact found for account ' + accountId);
        }
        
        quote.SBQQ__Opportunity2__c = opportunityId;
        quote.SBQQ__StartDate__c = System.today();
        quote.SBQQ__PaymentTerms__c = 'net 30';
        quote.ApprovalStatus__c = 'Draft';
        quote.SBQQ__Type__c = 'Quote';
        quote.SBQQ__ExpirationDate__c = Date.today().addDays(30);
        quote.SBQQ__priceBookId__c = priceBookId;
        quote.CurrencyIsoCode = currencyCode;
        quote.SBQQ__StartDate__c = System.Today();
        quote.SBQQ__EndDate__c = System.Today().addDays(30);
        // quote.AVA_SFCPQ__Quote_AutomateTaxCalculation__c = true;

        insert quote;
        System.debug('Quote Created - ID: ' + quote.Id);
        return quote;
    }

    private static List<SBQQ__QuoteLine__c> createQuoteLinesFromCart(Id quoteId, List<CartItem> cartItems) {
        System.debug('=== Creating Quote Lines ===');
        System.debug('QuoteId: ' + quoteId + ', Cart Items: ' + cartItems.size());
        
        List<SBQQ__QuoteLine__c> quoteLineList = new List<SBQQ__QuoteLine__c>();
        
        for(CartItem cartItem : cartItems) {
            String key = priceBookId + '-' + cartItem.Product2Id;
            System.debug('Processing CartItem - ProductId: ' + cartItem.Product2Id + ', Quantity: ' + cartItem.Quantity + ', SalesPrice: ' + cartItem.SalesPrice);
            
            SBQQ__QuoteLine__c quoteLine = new SBQQ__QuoteLine__c();
            quoteLine.SBQQ__Quote__c = quoteId;
            quoteLine.SBQQ__Quantity__c = cartItem.Quantity;
            quoteLine.SBQQ__Product__c = cartItem.Product2Id;
            quoteLine.SBQQ__ListPrice__c = cartItem.UnitAdjustedPrice;
            quoteLine.SBQQ__NetPrice__c = cartItem.SalesPrice;
            quoteLine.CurrencyIsoCode = cartItem.CurrencyIsoCode;
            
            quoteLine.SBQQ__PricingMethod__c = cartItem.Product2.SBQQ__PricingMethod__c != null ? cartItem.Product2.SBQQ__PricingMethod__c : 'List';
            quoteLine.SBQQ__PricebookEntryId__c = priceBookEntryMap.get(key)?.Id;
            // quoteLine.SBQQ__ChargeType__c = 'One-Time'; //---- Product field - SBQQ__ChargeType__c ----
            quoteLine.SBQQ__ChargeType__c = productMap.get(cartItem.Product2Id).SBQQ__ChargeType__c;
            quoteLine.SR_Effective_Start_Date__c = System.Today();
            quoteLine.SR_Effective_End_Date__c = System.Today().addDays(30);
            
            if(priceBookEntryMap.get(key) == null) {
                System.debug('WARNING: No PricebookEntry found for key: ' + key);
            }
            
            Product2 product = productMap.get(cartItem.Product2Id);
            if(product != null && cartItem.Product2Id != null && cartItem.product2.SBQQ__SubscriptionType__c != null && cartItem.product2.SBQQ__SubscriptionPricing__c != null) {
                System.debug('Adding subscription fields for Product: ' + cartItem.Product2Id);
                quoteLine.SBQQ__DefaultSubscriptionTerm__c = product.SBQQ__SubscriptionTerm__c != null ? product.SBQQ__SubscriptionTerm__c : 12;
                quoteLine.SBQQ__SubscriptionBase__c = product.SBQQ__SubscriptionBase__c;
                quoteLine.SBQQ__SubscriptionPricing__c = product.SBQQ__SubscriptionPricing__c;
                quoteLine.SBQQ__SubscriptionType__c = product.SBQQ__SubscriptionType__c;
                quoteLine.SBQQ__ProductSubscriptionType__c = product.SBQQ__SubscriptionType__c;
            } else {
                System.debug('Product is not a subscription product: ' + cartItem.Product2Id);
            }
            
            quoteLineList.add(quoteLine);
        }
        
        if(!quoteLineList.isEmpty()) {
            System.debug('Inserting ' + quoteLineList.size() + ' quote line(s)');
            insert quoteLineList;
            System.debug('Quote lines inserted successfully');
        }
        
        return quoteLineList;
    }

    public static Map<String, PricebookEntry> setPriceBookEntryMap(String CurrencyIsoCode, Set<Id> productIdsInCart){
        System.debug('=== Setting PriceBook Entry Map ===');
        System.debug('CurrencyIsoCode: ' + CurrencyIsoCode + ', Product Count: ' + productIdsInCart.size());
        
        if(String.isBlank(CurrencyIsoCode)){
            System.debug('ERROR: Missing CurrencyIsoCode. Returning empty map.');
            return new Map<String, PricebookEntry>();
        }

        Map<String, PricebookEntry> localPriceBookEntryMap = new Map<String, PricebookEntry>();
        List<PricebookEntry> pbeList = [Select Id, Pricebook2Id, Product2Id, CurrencyIsoCode from PricebookEntry where CurrencyIsoCode =: CurrencyIsoCode AND Product2Id IN :productIdsInCart];
        
        System.debug('PricebookEntries Found: ' + pbeList.size());
        
        if(!pbeList.isEmpty()){
            for(PricebookEntry pbEntry: pbeList){
                if(pbEntry.Pricebook2Id != null && pbEntry.Product2Id != null){
                    priceBookId = pbEntry.Pricebook2Id;
                    localPriceBookEntryMap.put(pbEntry.Pricebook2Id + '-' + pbEntry.Product2Id, pbEntry);
                }
            }
            System.debug('PriceBookId set to: ' + priceBookId);
        } else {
            System.debug('WARNING: No PricebookEntries found for the given criteria');
        }
        
        return localPriceBookEntryMap;
    }

    public static Map<Id, Product2> setProductMap(Set<Id> productIdsInCart){
        System.debug('=== Setting Product Map ===');
        System.debug('Product IDs Count: ' + productIdsInCart.size());
        
        Map<Id, Product2> localProductMap = new Map<Id, Product2>([Select Id, Name, SBQQ__SubscriptionPricing__c, SBQQ__SubscriptionType__c, SBQQ__SubscriptionTerm__c, SBQQ__ChargeType__c, SBQQ__SubscriptionBase__c from Product2 where SBQQ__SubscriptionPricing__c != null and SBQQ__SubscriptionType__c != null AND Id IN : productIdsInCart]);
        
        System.debug('Subscription Products Found: ' + localProductMap.size());
        return localProductMap;
    }

    public static String getProductLineForOpportunity(List<CartItem> cartItems){
        System.debug('=== Determining Product Line for Opportunity ===');
        
        Map<String, Integer> productLineCount = new Map<String, Integer>();
        for(CartItem ct: cartItems){
            if(ct.Product2 != null && ct.Product2.ProductLine__c != null){
                if(productLineCount.containsKey(ct.Product2.ProductLine__c)){
                    Integer currentCount = productLineCount.get(ct.Product2.ProductLine__c);
                    productLineCount.put(ct.Product2.ProductLine__c, currentCount + 1);
                } else {
                    productLineCount.put(ct.Product2.ProductLine__c, 1);
                }
            }
        }

        System.debug('Product Line Distribution: ' + productLineCount);

        String maxProductLine = '';
        Integer maxCount = 0;
        for(String val: productLineCount.keySet()){
            if(productLineCount.get(val) > maxCount){
                maxProductLine = val;
                maxCount = productLineCount.get(val);
            }
        }
        
        System.debug('Selected Product Line: ' + maxProductLine + ' (Count: ' + maxCount + ')');
        return maxProductLine;
    }


    public static Account getAccountDetails(Id accountId){
        System.debug('=== Getting Account Details ===');
        System.debug('Account ID: ' + accountId);
    
        return [
            SELECT Id, Primary_Bill_To__c, Primary_Ship_To__c,(SELECT Id FROM Contacts LIMIT 1) 
            FROM Account 
            WHERE Id = :accountId 
            LIMIT 1
        ];
    }

    public static Id setContact(Id ownerId, Id accountId){
        System.debug('=== Getting Contact Details ===');
        System.debug('ownerId: ' + ownerId);

        Id primaryContactId = null;
    
        // If account has invoice delivery Contact OR return User's parent contact-
        try {

            List<Contact> conList = [SELECT Id, AccountId FROM Contact WHERE AccountId = :accountId AND Invoice_Delivery__c = true LIMIT 1];
            if (!conList.isEmpty()) {
                primaryContactId = conList[0].Id;
                System.debug('Found ContactId: ' + primaryContactId);
                return primaryContactId;
            }
            else{
                List<User> users = [SELECT Id, ContactId FROM User WHERE Id = :ownerId LIMIT 1];
            
                if (!users.isEmpty() && users[0].ContactId != null) {
                    System.debug('Found ContactId: ' + users[0].ContactId);
                    primaryContactId = users[0].ContactId;
                    return primaryContactId;
                } else {
                    System.debug('WARNING: No ContactId found for User: ' + ownerId);
                    return null;
                }
            }
        } catch (Exception e) {
            System.debug('ERROR getting contact for user: ' + e.getMessage());
            return null;
        }
    }

    public static Id setBillTo(Id accountId){
        System.debug('=== Getting Bill To Details ===');
        System.debug('Account ID: ' + accountId);
    
        List<Bill_To_Ship_To__c> BillList = [Select Id from Bill_To_Ship_To__c where account__c =: accountId];
        if(!BillList.isEmpty()){
            return BillList[0].Id;
        }
        else{
            return null;
        }
    }

    @AuraEnabled
    public static String getCartStatus(Id cartId) {
        try {
            WebCart cart = [SELECT Status FROM WebCart WHERE Id = :cartId LIMIT 1];
            return cart.Status;
        } catch (Exception e) {
            throw new AuraHandledException('Error: ' + e.getMessage());
        }
    }


    public class QuoteResponse{
        @AuraEnabled
        public Boolean success { get; set; }
        @AuraEnabled
        public String message { get; set; }
        @AuraEnabled
        public QuoteSummary quoteSummary { get; set; }
        @AuraEnabled
        public Boolean isExistingOpportunity { get; set; }
    }

    public class QuoteSummary {
        @AuraEnabled
        public Id quoteId { get; set; }
        @AuraEnabled
        public String quoteName { get; set; }
        @AuraEnabled
        public Decimal netAmount { get; set; }
        @AuraEnabled
        public Integer lineItemCount { get; set; }
        @AuraEnabled
        public String status { get; set; }
        @AuraEnabled
        public Date expirationDate { get; set; }
        @AuraEnabled
        public Id opportunityId { get; set; }
        @AuraEnabled
        public Decimal totalTaxAmount { get; set; }     
        
    }

    public class OpportunityCheckResult {
        public Boolean exists { get; set; }
        public Id opportunityId { get; set; }
        public Id quoteId { get; set; }

        public OpportunityCheckResult(){
            this.exists = false;
        }
    }
}