public without sharing class ISW_CreateCPQData {
    
    public static Map<String, Map<String, Object>> productDataMap = new Map<String, Map<String, Object>>();
    private static Id priceBookId;
    private static Map<String, PricebookEntry> priceBookEntryMap;
    private static Map<Id, Product2> productMap;
    private static Id contactId;
    
    @AuraEnabled
    public static QuoteResponse createOpportunitiesAndQuotesFromCartData(String cartId){
        
        try {
            if(cartId == null){
                throw new AuraHandledException('Cart ID is required');
            }
            
            Map<Id, WebCart> cartMap = new Map<Id, webCart>([SELECT Id, AccountId, account.Name, WebStoreId, GrandTotalAmount,currencyIsoCode, OwnerId,(select Id, Product2Id, Quantity,UnitAdjustedPrice,product2.Family, TotalPrice,NetUnitPrice, SalesPrice, Product2.SBQQ__SubscriptionType__c, Product2.SBQQ__SubscriptionPricing__c,Product2.SBQQ__PricingMethod__c, Product2.ProductLine__c, CurrencyIsoCode from CartItems) FROM WebCart WHERE Id = :cartId]);
            
            if(cartMap.isEmpty()){
                QuoteResponse errorResponse = new QuoteResponse();
                errorResponse.success = false;
                errorResponse.message = 'Cart not found';
                return errorResponse;
            }
            
            WebCart cart = cartMap.get(cartId);
            
            if(cart.CartItems == null || cart.CartItems.isEmpty()){
                QuoteResponse errorResponse = new QuoteResponse();
                errorResponse.success = false;
                errorResponse.message = 'Cart is empty';
                return errorResponse;
            }
            
            Set<Id> productIdsInCart = new Set<Id>();
            for(CartItem ct: cart.cartItems){
                if(ct.Product2Id != null){
                    productIdsInCart.add(ct.Product2Id);
                }
            }
            
            String productLineForOpportunity = getProductLineForOpportunity(cart.cartItems);
            
            Account acc = [Select CurrencyIsoCode FROM Account WHERE Id = :cart.AccountId LIMIT 1];
            String AccountCurrencyIsoCode = acc.CurrencyIsoCode;
            
            if(String.isBlank(AccountCurrencyIsoCode)){
                QuoteResponse errorResponse = new QuoteResponse();
                errorResponse.success = false;
                errorResponse.message = 'Account currency is not set';
                return errorResponse;
            }
            
            priceBookEntryMap = setPriceBookEntryMap(AccountCurrencyIsoCode, productIdsInCart);
            productMap = setProductMap(productIdsInCart);
            contactId = setContact(cart.OwnerID, cart.AccountId);
            
            if(priceBookId == null){
                QuoteResponse errorResponse = new QuoteResponse();
                errorResponse.success = false;
                errorResponse.message = 'No pricebook found for currency: ' + AccountCurrencyIsoCode;
                return errorResponse;
            }
            
            OpportunityCheckResult checkResult = verifyExistingOpportunityAndQuote(cartId);
            
            if(checkResult.exists && checkResult.quoteId != null){
                return updateExistingQuote(checkResult, cartMap);
            } else if(checkResult.exists && checkResult.quoteId == null){
                return createQuoteForExistingOpportunity(checkResult, cartMap);
            } else {
                return createNewOpportunityAndQuote(cartMap, productLineForOpportunity);
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.createOpportunitiesAndQuotesFromCartData',
                'WebCart',
                cartId,
                e
            );
            throw new AuraHandledException('Error creating quote: ' + e.getMessage());
        }
    }
    
    public static OpportunityCheckResult verifyExistingOpportunityAndQuote(String cartId){
        
        List<Opportunity> existingList = [
            SELECT Id, Name, ISW_Cart_Id__c,(SELECT Id, SBQQ__NetAmount__c, SBQQ__LineItemCount__c, Name FROM SBQQ__Quotes2__r  Order by lastModifiedDate desc LIMIT 1) FROM Opportunity WHERE ISW_Cart_Id__c = :cartId 
            AND StageName NOT IN ('Closed Won', 'Closed Lost')
            LIMIT 1
        ];
        
        OpportunityCheckResult result = new OpportunityCheckResult();
        if(!existingList.isEmpty()){
            result.exists = true;
            result.opportunityId = existingList[0].Id;
            
            if(!existingList[0].SBQQ__Quotes2__r.isEmpty()) {
                result.quoteId = existingList[0].SBQQ__Quotes2__r[0].Id;
            }
        }
        
        return result;
    }
    
    public static QuoteResponse createNewOpportunityAndQuote(Map<Id, WebCart> cartMap, String productLine){
        
        QuoteResponse Response = new QuoteResponse();
        List<Id> oppIds = new List<Id>();
        Id quoteId = null;
        
        try{
            WebCart cart = cartMap.values()[0];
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
                opp.Primary_ERP_System1__c = getOrCreateSystemRecord(cart.AccountId);
                oppList.add(opp);
            }
            
            if(!oppList.isEmpty()){
                insert oppList;
                oppIds.add(oppList[0].Id);
            }
            
            SBQQ__Quote__c quote = createQuote(oppList[0].AccountId, oppList[0].Id, oppList[0].CurrencyIsoCode);
            quoteId = quote.Id;
            
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(quote.Id, cart.CartItems);

            //triggerAvalaraTaxCalculation(quote.Id);
            
            SBQQ__Quote__c createdQuote = [SELECT Id, Name, SBQQ__NetAmount__c, SBQQ__LineItemCount__c,
                                           ApprovalStatus__c, SBQQ__ExpirationDate__c ,Net_Amount_With_Tax__c, AVA_SFCPQ__SalesTaxAmount__c
                                           FROM SBQQ__Quote__c WHERE Id = :quote.Id];
            
            
            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = createdQuote.Id;
            summary.quoteName = createdQuote.Name;
            summary.netAmount = createdQuote.Net_Amount_With_Tax__c;
            summary.subtotal = createdQuote.SBQQ__NetAmount__c;
            summary.status = createdQuote.ApprovalStatus__c;
            summary.expirationDate = createdQuote.SBQQ__ExpirationDate__c;
            summary.totalTaxAmount = createdQuote.AVA_SFCPQ__SalesTaxAmount__c;
            summary.opportunityId = oppList[0].Id;
            summary.lineItemCount = createdQuote.SBQQ__LineItemCount__c;
            
            Response.quoteSummary = summary;
            Response.success = true;
            Response.isExistingOpportunity = false;
            Response.message = 'Quote created successfully';
            
            
        }catch(Exception e){
            String recordIds = '';
            if (!oppIds.isEmpty()) {
                recordIds = String.valueOf(oppIds[0]);
            }
            if (quoteId != null) {
                recordIds += (String.isNotBlank(recordIds) ? ',' : '') + quoteId;
            }
            
            createErrorLog(
                'ISW_CreateCPQData.createNewOpportunityAndQuote',
                'Opportunity/Quote',
                recordIds,
                e
            );
            
            Response.success = false;
            Response.message = e.getMessage();
        }
        
        return Response;
    }
    
    public static QuoteResponse updateExistingQuote(OpportunityCheckResult checkResult, Map<Id, WebCart> cartMap){
        
        QuoteResponse response = new QuoteResponse();
        
        try {
            WebCart cart = cartMap.values()[0];
            
            List<SBQQ__QuoteLine__c> existingLines = [
                SELECT Id 
                FROM SBQQ__QuoteLine__c 
                WHERE SBQQ__Quote__c = :checkResult.quoteId
            ];
            
            if(!existingLines.isEmpty()) {
                delete existingLines;
            }
            
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(checkResult.quoteId, cart.CartItems);
            
            //triggerAvalaraTaxCalculation(checkResult.quoteId);
            
            SBQQ__Quote__c quoteToUpdate = new SBQQ__Quote__c(
                Id = checkResult.quoteId,
                SBQQ__ExpirationDate__c = Date.today().addDays(30)
            );
            
            update quoteToUpdate;

           
            SBQQ__Quote__c updatedQuote = [
                SELECT Id, Name, SBQQ__NetAmount__c, SBQQ__LineItemCount__c,ApprovalStatus__c, SBQQ__ExpirationDate__c,Net_Amount_With_Tax__c, AVA_SFCPQ__SalesTaxAmount__c 
                FROM SBQQ__Quote__c 
                WHERE Id = :checkResult.quoteId
            ];
            
            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = updatedQuote.Id;
            summary.quoteName = updatedQuote.Name;
            summary.netAmount = updatedQuote.Net_Amount_With_Tax__c;
            summary.subtotal = updatedQuote.SBQQ__NetAmount__c;
            summary.status = updatedQuote.ApprovalStatus__c;
            summary.expirationDate = updatedQuote.SBQQ__ExpirationDate__c;
            summary.opportunityId = checkResult.opportunityId;
            summary.totalTaxAmount = updatedQuote.AVA_SFCPQ__SalesTaxAmount__c;
            summary.lineItemCount = updatedQuote.SBQQ__LineItemCount__c;
            
            response.quoteSummary = summary;
            response.success = true;
            response.isExistingOpportunity = true;
            response.message = 'Quote updated successfully';
            
            
        } catch(Exception e) {
            String recordIds = checkResult.quoteId + ',' + checkResult.opportunityId;
            createErrorLog(
                'ISW_CreateCPQData.updateExistingQuote',
                'SBQQ__Quote__c',
                recordIds,
                e
            );
            
            response.success = false;
            response.message = e.getMessage();
        }
        
        return response;
    }
    
    public static QuoteResponse createQuoteForExistingOpportunity(OpportunityCheckResult checkResult, Map<Id, WebCart> cartMap){
        
        QuoteResponse response = new QuoteResponse();
        Id quoteId = null;
        
        try {
            WebCart cart = cartMap.values()[0];
            
            Opportunity existingOpp = [
                SELECT Id, AccountId, CurrencyIsoCode, Bill_To_Account__c, Product_Line__c
                FROM Opportunity 
                WHERE Id = :checkResult.opportunityId 
                LIMIT 1
            ];
            
            SBQQ__Quote__c quote = createQuote(existingOpp.AccountId, existingOpp.Id, existingOpp.CurrencyIsoCode);
            quoteId = quote.Id;
            
            List<SBQQ__QuoteLine__c> quoteLineList = createQuoteLinesFromCart(quote.Id, cart.CartItems);
            
            //triggerAvalaraTaxCalculation(quote.Id);

            SBQQ__Quote__c createdQuote = [
                SELECT Id, Name, SBQQ__NetAmount__c, AVA_SFCPQ__SalesTaxAmount__c,SBQQ__LineItemCount__c,Net_Amount_With_Tax__c,ApprovalStatus__c, SBQQ__ExpirationDate__c, (select SBQQ__Quantity__c, SBQQ__Number__c from SBQQ__LineItems__r)
                FROM SBQQ__Quote__c
                WHERE Id = :quote.Id
            ];
           
            
            QuoteSummary summary = new QuoteSummary();
            summary.quoteId = createdQuote.Id;
            summary.quoteName = createdQuote.Name;
            summary.netAmount = createdQuote.Net_Amount_With_Tax__c;
            summary.subtotal = createdQuote.SBQQ__NetAmount__c;
            summary.status = createdQuote.ApprovalStatus__c;
            summary.expirationDate = createdQuote.SBQQ__ExpirationDate__c;
            summary.opportunityId = checkResult.opportunityId;
            summary.totalTaxAmount = createdQuote.AVA_SFCPQ__SalesTaxAmount__c;
            summary.lineItemCount = createdQuote.SBQQ__LineItemCount__c;
            
            response.quoteSummary = summary;
            response.success = true;
            response.isExistingOpportunity = true;
            response.message = 'Quote created for existing opportunity';
            
            
        } catch(Exception e) {
            String recordIds = String.valueOf(checkResult.opportunityId);
            if (quoteId != null) {
                recordIds += ',' + quoteId;
            }
            
            createErrorLog(
                'ISW_CreateCPQData.createQuoteForExistingOpportunity',
                'Opportunity/Quote',
                recordIds,
                e
            );
            
            response.success = false;
            response.message = e.getMessage();
        } 
        
        return response;
    }
    
    private static SBQQ__Quote__c createQuote(Id accountId, Id opportunityId, String currencyCode) {
        
        Account acc = getAccountDetails(accountId);
        
        SBQQ__Quote__c quote = new SBQQ__Quote__c();
        quote.SBQQ__Account__c = accountId;
        quote.Bill_To_Account__c = accountId;
        quote.Bill_To_Address__c = acc.Primary_Bill_To__c;
        quote.Ship_To_Address__c = acc.Primary_Ship_To__c;
        
        if (!acc.Contacts.isEmpty()) {
            quote.SBQQ__PrimaryContact__c = acc.Contacts[0].Id;
        }
        
        quote.SBQQ__Opportunity2__c = opportunityId;
        quote.SBQQ__StartDate__c = System.today();
        quote.SBQQ__PaymentTerms__c = 'net 30';
        quote.ApprovalStatus__c = 'Draft';
        quote.SBQQ__Type__c = 'Quote';
        quote.SBQQ__ExpirationDate__c = Date.today().addDays(30);
        quote.CurrencyIsoCode = currencyCode;
        quote.SBQQ__StartDate__c = System.Today();
        quote.SBQQ__OrderBy__c ='SBQQ__SubscriptionTerm__c';
        quote.SBQQ__ContractingMethod__c ='By Subscription End Date';
      // Set Subscription Term to null for Amendment or Renewal quotes; otherwise default to 12 months.
        if(quote.SBQQ__Type__c=='Amendment' || quote.SBQQ__Type__c=='Renewal'){
             quote.SBQQ__SubscriptionTerm__c = null;
        }else{
            quote.SBQQ__SubscriptionTerm__c = 12;
            quote.SBQQ__priceBookId__c = priceBookId;
        }
        
        
        insert quote;
        return quote;
    }
    
    private static List<SBQQ__QuoteLine__c> createQuoteLinesFromCart(Id quoteId, List<CartItem> cartItems) {
        
        List<SBQQ__QuoteLine__c> quoteLineList = new List<SBQQ__QuoteLine__c>();
        
        for(CartItem cartItem : cartItems) {
            String key = priceBookId + '-' + cartItem.Product2Id;
            
            SBQQ__QuoteLine__c quoteLine = new SBQQ__QuoteLine__c();
            quoteLine.SBQQ__Quote__c = quoteId;
            quoteLine.SBQQ__Quantity__c = cartItem.Quantity;
            quoteLine.SBQQ__Product__c = cartItem.Product2Id;
            quoteLine.SBQQ__ListPrice__c = cartItem.UnitAdjustedPrice;
            quoteLine.SBQQ__NetPrice__c = cartItem.SalesPrice;
            quoteLine.CurrencyIsoCode = cartItem.CurrencyIsoCode;
            quoteLine.SBQQ__PricebookEntryId__c = priceBookEntryMap.get(key)?.Id;
            quoteLine.SBQQ__StartDate__c = System.Today();
            
            Product2 product = productMap.get(cartItem.Product2Id);
            //if(product != null && cartItem.Product2Id != null && cartItem.product2.SBQQ__SubscriptionType__c != null && cartItem.product2.SBQQ__SubscriptionPricing__c != null) {
                if(product != null && cartItem.Product2Id != null) {
                quoteLine.SBQQ__DefaultSubscriptionTerm__c = product.SBQQ__SubscriptionTerm__c != null ? product.SBQQ__SubscriptionTerm__c : 12;
                quoteLine.SBQQ__SubscriptionTerm__c = product.SBQQ__SubscriptionTerm__c;
                quoteLine.SBQQ__SubscriptionPricing__c = product.SBQQ__SubscriptionPricing__c;
                quoteLine.SBQQ__SubscriptionType__c = product.SBQQ__SubscriptionType__c;
                quoteLine.SBQQ__ProductSubscriptionType__c = product.SBQQ__SubscriptionType__c;
                quoteline.SBQQ__ChargeType__c = product.SBQQ__ChargeType__c;
                quoteline.SBQQ__BillingType__c = product.SBQQ__BillingType__c;
                quoteline.SBQQ__BillingFrequency__c = product.SBQQ__BillingFrequency__c;
                quoteline.SBQQ__Taxable__c = product.SBQQ__Taxable__c;
                quoteline.SBQQ__TaxCode__c = product.SBQQ__TaxCode__c;
                quoteline.Business_Category__c = product.Business_Category__c;
                quoteline.SBQQ__SubscriptionBase__c = product.SBQQ__SubscriptionBase__c;
                quoteline.Family__c = product.Family__c;
                quoteline.ProductLine__c = product.ProductLine__c;
                quoteline.ProductType__c = product.ProductType__c;
                quoteline.LicenseType__c = product.LicenseType__c;
                quoteLine.Family__c = product.Family__c;
                quoteLine.Product_Category__c = product.Product_Category__c;
                quoteline.SBQQ__SubscriptionPercent__c = product.SBQQ__SubscriptionPercent__c;
                quoteline.SBQQ__SubscriptionCategory__c = product.SBQQ__SubscriptionCategory__c;
                quoteline.SBQQ__DiscountSchedule__c = product.SBQQ__DiscountSchedule__c;
                quoteline.SBQQ__TermDiscountSchedule__c = product.SBQQ__TermDiscountSchedule__c;
                quoteline.SBQQ__PricingMethod__c = product.SBQQ__PricingMethod__c;
                quoteLine.SBQQ__EndDate__c = system.Today().addMonths(Integer.valueOf(product.SBQQ__SubscriptionTerm__c)).addDays(-1);
            }
            
            quoteLineList.add(quoteLine);
        }
        
        if(!quoteLineList.isEmpty()) {
            insert quoteLineList;
        }

        
        
        return quoteLineList;
    }
    
    public static Map<String, PricebookEntry> setPriceBookEntryMap(String CurrencyIsoCode, Set<Id> productIdsInCart){
        
        if(String.isBlank(CurrencyIsoCode)){
            return new Map<String, PricebookEntry>();
        }
        
        Map<String, PricebookEntry> localPriceBookEntryMap = new Map<String, PricebookEntry>();
        List<PricebookEntry> pbeList = [Select Id, Pricebook2Id, Product2Id, CurrencyIsoCode from PricebookEntry where CurrencyIsoCode =: CurrencyIsoCode AND Product2Id IN :productIdsInCart];
        
        if(!pbeList.isEmpty()){
            for(PricebookEntry pbEntry: pbeList){
                if(pbEntry.Pricebook2Id != null && pbEntry.Product2Id != null){
                    priceBookId = pbEntry.Pricebook2Id;
                    localPriceBookEntryMap.put(pbEntry.Pricebook2Id + '-' + pbEntry.Product2Id, pbEntry);
                }
            }
        }
        
        return localPriceBookEntryMap;
    }
    
    public static Map<Id, Product2> setProductMap(Set<Id> productIdsInCart){
        
        Map<Id, Product2> localProductMap = new Map<Id, Product2>([Select Id, Name,ProductCode,Business_Category__c,StockKeepingUnit,Product_Category__c,Business_Line__c,
                                                                   SBQQ__SubscriptionPricing__c, SBQQ__SubscriptionType__c, SBQQ__SubscriptionTerm__c, SBQQ__SubscriptionBase__c,Family__c,Family,ProductLine__c,ProductType__c,LicenseType__c,
                                                                   MaintenanceType__c,SBQQ__PricingMethod__c,SBQQ__CostSchedule__c,SBQQ__SubscriptionPercent__c,SBQQ__SubscriptionCategory__c,SBQQ__IncludeInMaintenance__c,
                                                                   SBQQ__ExcludeFromMaintenance__c,SBQQ__DiscountSchedule__c,SBQQ__TermDiscountSchedule__c,SBQQ__AssetConversion__c,SBQQ__ChargeType__c,SBQQ__BillingType__c,SBQQ__BillingFrequency__c,
                                                                   blng__BillingRule__c,blng__RevenueRecognitionRule__c,blng__TaxRule__c,SBQQ__Taxable__c,SBQQ__TaxCode__c  
                                                                   FROM Product2 
                                                                   WHERE Id IN : productIdsInCart]); 
        return localProductMap;
    }
    
    public static String getProductLineForOpportunity(List<CartItem> cartItems){
        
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
        
        String maxProductLine = '';
        Integer maxCount = 0;
        for(String val: productLineCount.keySet()){
            if(productLineCount.get(val) > maxCount){
                maxProductLine = val;
                maxCount = productLineCount.get(val);
            }
        }
        return maxProductLine;
    }
    
    public static Account getAccountDetails(Id accountId){
        return [
            SELECT Id, Primary_Bill_To__c, Primary_Ship_To__c,(SELECT Id FROM Contacts LIMIT 1) 
            FROM Account 
            WHERE Id = :accountId 
            LIMIT 1
        ];
    }
    
    public static Id setContact(Id ownerId, Id accountId){
        
        Id primaryContactId = null;
        
        try {
            List<Contact> conList = [SELECT Id, AccountId FROM Contact WHERE AccountId = :accountId AND Invoice_Delivery__c = true LIMIT 1];
            if (!conList.isEmpty()) {
                primaryContactId = conList[0].Id;
                return primaryContactId;
            }
            else{
                List<User> users = [SELECT Id, ContactId FROM User WHERE Id = :ownerId LIMIT 1];
                
                if (!users.isEmpty() && users[0].ContactId != null) {
                    primaryContactId = users[0].ContactId;
                    return primaryContactId;
                } else {
                    return null;
                }
            }
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.setContact',
                'Contact',
                String.valueOf(ownerId) + ',' + String.valueOf(accountId),
                e
            );
            return null;
        }
    }
    
    @AuraEnabled
    public static String getCartStatus(Id cartId) {
        try {
            WebCart cart = [SELECT Status FROM WebCart WHERE Id = :cartId LIMIT 1];
            return cart.Status;
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.getCartStatus',
                'WebCart',
                String.valueOf(cartId),
                e
            );
            throw new AuraHandledException('Error: ' + e.getMessage());
        }
    }
    
    @AuraEnabled(cacheable=false)
    public static Bill_To_Ship_To__c getBillToShipTo(String accountId) {
        try {
            if (String.isBlank(accountId)) {
                throw new AuraHandledException('Account Id is required');
            }
            
            List<Bill_To_Ship_To__c> primaryRecords = [
                SELECT Id, Attention_To__c, Country_Picklist__c, Country__c,
                Street_1__c, Street_2__c, City__c, State__c, 
                Zip_Postal_Code__c, Primary_Bill_To__c, Primary_Ship_To__c,
                Account__c, Account_Name__c
                FROM Bill_To_Ship_To__c 
                WHERE Account__c = :accountId 
                AND (Primary_Bill_To__c = true OR Primary_Ship_To__c = true)
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            
            if (!primaryRecords.isEmpty()) {
                return primaryRecords[0];
            }
            
            List<Bill_To_Ship_To__c> anyRecords = [
                SELECT Id, Attention_To__c, Country_Picklist__c, Country__c,
                Street_1__c, Street_2__c, City__c, State__c, 
                Zip_Postal_Code__c, Primary_Bill_To__c, Primary_Ship_To__c,
                Account__c, Account_Name__c
                FROM Bill_To_Ship_To__c 
                WHERE Account__c = :accountId
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            
            if (!anyRecords.isEmpty()) {
                return anyRecords[0];
            }
            
            return null;
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.getBillToShipTo',
                'Bill_To_Ship_To__c',
                accountId,
                e
            );
            throw new AuraHandledException('Error fetching Bill To Ship To: ' + e.getMessage());
        }
    }
    
    @AuraEnabled
    public static Bill_To_Ship_To__c saveBillToShipTo(String billToShipToData) {
        String accountId = null;
        Id recordId = null;
        
        try {
            if (String.isBlank(billToShipToData)) {
                throw new AuraHandledException('Bill To Ship To data is required');
            }
            
            Map<String, Object> dataMap = (Map<String, Object>) JSON.deserializeUntyped(billToShipToData);
            
            accountId = (String) dataMap.get('Account__c');
            
            // ✅ Check for existing primary Bill To Ship To record
            // ✅ FIXED: Query Account__c field so we can access it later
            List<Bill_To_Ship_To__c> existingRecords = [
                SELECT Id, Account__c, Primary_Bill_To__c, Primary_Ship_To__c,
                    Attention_To__c, Country_Picklist__c, Country__c,
                    Street_1__c, Street_2__c, City__c, State__c, Zip_Postal_Code__c
                FROM Bill_To_Ship_To__c 
                WHERE Account__c = :accountId
                AND (Primary_Bill_To__c = true OR Primary_Ship_To__c = true)
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            
            Bill_To_Ship_To__c record;
            Boolean isNewRecord = existingRecords.isEmpty();
            
            if (isNewRecord) {
                // ✅ Create new record
                record = new Bill_To_Ship_To__c();
                record.Account__c = accountId;
                record.Primary_Bill_To__c = true;
                record.Primary_Ship_To__c = true;
                System.debug('📝 Creating new Bill_To_Ship_To record for Account: ' + accountId);
            } else {
                // ✅ Update existing record
                record = existingRecords[0];
                System.debug('📝 Updating existing Bill_To_Ship_To: ' + record.Id);
            }
            
            // ✅ Update all fields (whether new or existing)
            record.Attention_To__c = (String) dataMap.get('Attention_To__c');
            record.Country_Picklist__c = (String) dataMap.get('Country_Picklist__c');
            record.Country__c = (String) dataMap.get('Country__c');
            record.Street_1__c = (String) dataMap.get('Street_1__c');
            record.Street_2__c = (String) dataMap.get('Street_2__c');
            record.City__c = (String) dataMap.get('City__c');
            record.State__c = (String) dataMap.get('State__c');
            record.Zip_Postal_Code__c = (String) dataMap.get('Zip_Postal_Code__c');
            
            
            // ✅ Validate required fields
            if (String.isBlank(record.Account__c)) {
                throw new AuraHandledException('Account is required');
            }
            if (String.isBlank(record.Street_1__c)) {
                throw new AuraHandledException('Street address is required');
            }
            if (String.isBlank(record.City__c)) {
                throw new AuraHandledException('City is required');
            }
            if (String.isBlank(record.State__c)) {
                throw new AuraHandledException('State is required');
            }
            if (String.isBlank(record.Zip_Postal_Code__c)) {
                throw new AuraHandledException('Zip/Postal code is required');
            }
            
            // ✅ Upsert (insert if new, update if existing)
            upsert record;
            recordId = record.Id;
            
            System.debug('✅ Bill_To_Ship_To saved successfully: ' + recordId);
            
            // ✅ Update Account Legal Entity (always, whether new or updated)
            try {
                Account acc = [SELECT Id, Legal_Entity__c, Primary_Bill_To__c, Primary_Ship_To__c FROM Account WHERE Id = :record.Account__c LIMIT 1];
                
                Id newLegalEntityId = getLegalEntity(record.Country_Picklist__c);
                
                // Only update if Legal Entity changed
                Boolean needsUpdate = false;
                
                if (acc.Primary_Bill_To__c != record.Id) {
                    acc.Primary_Bill_To__c = record.Id;
                    needsUpdate = true;
                }
                if (acc.Primary_Ship_To__c != record.Id) {
                    acc.Primary_Ship_To__c = record.Id;
                    needsUpdate = true;
                }
                if (acc.Legal_Entity__c != newLegalEntityId) {
                    acc.Legal_Entity__c = newLegalEntityId;
                    needsUpdate = true;
                }
                
                if (needsUpdate) {
                    update acc;
                    System.debug('✅ Account updated with Primary addresses and Legal Entity');
                } else {
                    System.debug('ℹ️ Account already up to date - no update needed');
                }
                
            } catch (Exception accException) {
                System.debug('❌ Error updating Account: ' + accException.getMessage());
                createErrorLog(
                    'ISW_CreateCPQData.saveBillToShipTo - Account Update',
                    'Account',
                    record.Account__c,
                    accException
                );
                // Don't throw - address was saved successfully even if account update failed
            }
            
            return record;
            
        } catch (DmlException e) {
            System.debug('❌ DML Error in saveBillToShipTo: ' + e.getDmlMessage(0));
            createErrorLog(
                'ISW_CreateCPQData.saveBillToShipTo',
                'Bill_To_Ship_To__c',
                accountId != null ? accountId + (recordId != null ? ',' + recordId : '') : '',
                e
            );
            throw new AuraHandledException('Error saving address: ' + e.getDmlMessage(0));
        } catch (Exception e) {
            System.debug('❌ General Error in saveBillToShipTo: ' + e.getMessage());
            System.debug('Stack trace: ' + e.getStackTraceString());
            createErrorLog(
                'ISW_CreateCPQData.saveBillToShipTo',
                'Bill_To_Ship_To__c',
                accountId != null ? accountId + (recordId != null ? ',' + recordId : '') : '',
                e
            );
            throw new AuraHandledException('Error saving Bill To Ship To: ' + e.getMessage());
        }
    }

    /**
     * @description Get Legal Entity based on country
     * US/Canada → ISW LLC
     * International → ISW International ULTD
     * @param country The country code or name (e.g., "US", "CA", "United States", "Canada")
     * @return Legal Entity Id
     */
    private static Id getLegalEntity(String country) {
        try {
            String legalEntityName;
            
            // Normalize country input for comparison
            String normalizedCountry = (country != null) ? country.trim().toUpperCase() : '';
            
            // Check if US or Canada
            if (normalizedCountry == 'US' || 
                normalizedCountry == 'USA' || 
                normalizedCountry == 'UNITED STATES' || 
                normalizedCountry == 'UNITED STATES OF AMERICA' ||
                normalizedCountry == 'CA' || 
                normalizedCountry == 'CAN' || 
                normalizedCountry == 'CANADA') {
                
                legalEntityName = 'ISW LLC';
                
            } else {
                // All other countries = International
                legalEntityName = 'ISW International ULTD';
            }
            
            // Query for the legal entity
            List<blng__LegalEntity__c> legalEntities = [
                SELECT Id, Name 
                FROM blng__LegalEntity__c 
                WHERE Name = :legalEntityName 
                LIMIT 1
            ];
            
            if (legalEntities.isEmpty()) {
                throw new AuraHandledException('Legal Entity not found: ' + legalEntityName);
            }
            
            return legalEntities[0].Id;
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.getLegalEntity',
                'blng__LegalEntity__c',
                'Country: ' + country,
                e
            );
            throw e;
        }
    }
    
    public static Id setBillTo(Id accountId){
        try {
            if (accountId == null) {
                return null;
            }
            
            List<Bill_To_Ship_To__c> primaryList = [
                SELECT Id 
                FROM Bill_To_Ship_To__c 
                WHERE Account__c = :accountId 
                AND Primary_Bill_To__c = true
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            
            if (!primaryList.isEmpty()) {
                return primaryList[0].Id;
            }
            
            List<Bill_To_Ship_To__c> anyList = [
                SELECT Id 
                FROM Bill_To_Ship_To__c 
                WHERE Account__c = :accountId 
                ORDER BY LastModifiedDate DESC
                LIMIT 1
            ];
            
            if (!anyList.isEmpty()) {
                return anyList[0].Id;
            }
            
            return null;
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.setBillTo',
                'Bill_To_Ship_To__c',
                String.valueOf(accountId),
                e
            );
            return null;
        }
    }

    /**
     * @description Get or create a System__c record for the account
     * Returns existing primary system or creates a new "Other ERP" system
     * @param accountId The Account Id
     * @return System__c record Id or null if error
     */
    private static Id getOrCreateSystemRecord(Id accountId) {
        if (accountId == null) {
            return null;
        }
        
        try {
            // Step 1: Check for existing primary System record
            List<System__c> existingSystems = [
                SELECT Id
                FROM System__c
                WHERE Account__c = :accountId
                AND Primary__c = true
                LIMIT 1
            ];
            
            if (!existingSystems.isEmpty()) {
                return existingSystems[0].Id;
            }
            
            // Step 2: Query System_Master__c for "Other ERP"
            List<Systems_Master__c> masterSystems = [
                SELECT Id 
                FROM Systems_Master__c 
                WHERE Name = 'Other ERP' 
                LIMIT 1
            ];
            
            if (masterSystems.isEmpty()) {
                // If no System_Master exists, log warning and return null
                System.debug('⚠️ No System_Master__c record found for "Other ERP"');
                return null;
            }
            
            Id masterSystemId = masterSystems[0].Id;
            
            // Step 3: Create new System record
            System__c newSystem = new System__c();
            newSystem.Name = 'Other ERP';
            newSystem.Account__c = accountId;
            newSystem.Systems_Master__c = masterSystemId;
            newSystem.Primary__c = true;
            newSystem.Date_Verified__c = System.today();
            
            insert newSystem;

            Account acc = [Select id, Primary_ERP_EPM_System__c from Account where Id =: accountId];
            acc.Primary_ERP_EPM_System__c = 'Other';
            update acc;
            
            return newSystem.Id;
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.getOrCreateSystemRecord',
                'System__c',
                String.valueOf(accountId),
                e
            );
            return null;
        }
    }
    
    @AuraEnabled(cacheable=true)
    public static List<Map<String,String>> getCountryPicklist() {
        List<Map<String,String>> options = new List<Map<String,String>>();
        Schema.DescribeFieldResult dfr = Bill_To_Ship_To__c.Country_Picklist__c.getDescribe();
        for (Schema.PicklistEntry e : dfr.getPicklistValues()) {
            options.add(new Map<String,String>{ 'label' => e.getLabel(), 'value' => e.getValue() });
        }
        return options;
    }
    
    
    public static void triggerAvalaraTaxCalculation(Id quoteId) {
        
        try {
            if (quoteId == null){
                return;
            } 
            
            SBQQ__Quote__c quoteToUpdate = new SBQQ__Quote__c(
                Id = quoteId,
                AVA_SFCPQ__Quote_AutomateTaxCalculation__c = true
            );
            update quoteToUpdate;
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_CreateCPQData.triggerAvalaraTaxCalculation',
                'SBQQ__Quote__c',
                String.valueOf(quoteId),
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
        public Decimal subtotal { get; set; }
        @AuraEnabled
        public Decimal lineItemCount { get; set; }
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