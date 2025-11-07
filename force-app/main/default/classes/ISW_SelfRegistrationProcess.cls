public without sharing class ISW_SelfRegistrationProcess {
    
    public class SignUpWrapper {
        @AuraEnabled public String firstName {get;set;}
        @AuraEnabled public String lastName {get;set;}
        @AuraEnabled public String email {get;set;}
        @AuraEnabled public String companyName {get;set;}
        @AuraEnabled public String cartId {get;set;} 
    }

    @AuraEnabled
    public static String selfRegistration(SignUpWrapper data) {
        String source = 'ECOMM';
        String fName = data.firstName;
        String lName = data.lastName;
        String email = data.email;
        String company = data.companyName;
        String cartId = data.cartId;

        Map<String, Object> request = new Map<String, Object>();
        request.put('fName', fName);
        request.put('lName', lName);
        request.put('email', email);
        request.put('source', source);
        request.put('company', company);
        request.put('cartId', cartId);

        String responseString;
        String returnMessage;

        try {

            // Serialize request to JSON
            responseString = JSON.serialize(request);

            // Call external handler
            String serviceResponse = PortalMgmtServiceHandler.registerUser(responseString);
            System.debug('PortalMgmtServiceHandler raw response: ' + serviceResponse);

            // Parse JSON response
            Map<String, Object> jsonMap = (Map<String, Object>) JSON.deserializeUntyped(serviceResponse);
            String result = (String) jsonMap.get('result');
            String accountId = (String) jsonMap.get('accountId');
            String userId = (String) jsonMap.get('userId');

            // Handle different response cases
            if ('User_Exists'.equals(result)) {
                returnMessage = 'User Already Registered';
            } else if ('User_Created'.equals(result)) {
                returnMessage = 'User Registration Successful';
                updateCartOwnership(cartId, userId, accountId);
            } else {
                returnMessage = 'User Registration Failed';
            }

            enableAsBuyer(accountId);
            assingBuyerPermission(userId);
            System.debug('Parsed registration result: ' + returnMessage);

        } catch (Exception e) {
            System.debug('Error during selfRegistration: ' + e.getMessage());
            returnMessage = 'An unexpected error occurred during registration.';
        }

        return returnMessage;
    }

    private static void enableAsBuyer(String accId) {

        Account[] Acc = [SELECT Id,Name FROM Account WHERE Id =:accId LIMIT 1];

        if(Acc != null && Acc.size() > 0) {
            Account custAcc = Acc[0];
            createBuyerAccount(custAcc);
            createBuyerGroupMember(custAcc);
            Id billtoShiptoId = CreateBillToShipTO(custAcc);
            createContactPointAddress(custAcc);
            updateAccountRequiredDatas(billtoShiptoId,custAcc);
        }
    }

    @future
    private static void assingBuyerPermission(String userId) {

        List<PermissionSetAssignment> psaList = [SELECT Id, AssigneeId FROM PermissionSetAssignment WHERE AssigneeId =:userId AND PermissionSet.Name = 'B2BBuyer'];
        if(psaList == null || psaList.size() == 0) {
            PermissionSetAssignment psa = new PermissionSetAssignment();
            psa.PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'B2BBuyer'].Id;
            psa.AssigneeId = userId;
            insert psa;
        }
    }
    
    private static void updateCartOwnership(String cartId, String userId, String accId) {

        WebCart[] cart = [SELECT Id,OwnerId,AccountId FROM WebCart WHERE Id =:cartId];

        if(cart != null && cart.size() > 0) {
            cart[0].OwnerId = userId;
            cart[0].AccountId = accId;

            update cart;
        }

    }

    private static void createBuyerAccount(Account acc) {

        BuyerAccount[] existing = [SELECT Id FROM BuyerAccount WHERE BuyerId = :acc.Id LIMIT 1];
        if (existing != null && existing.size() > 0) {
            return;
        } else {
            BuyerAccount buyAcc = new BuyerAccount();
            buyAcc.Name = acc.Name;
            buyAcc.BuyerId = acc.Id;
            buyAcc.IsActive = true;
            insert buyAcc;
        }
    }

    private static void createBuyerGroupMember(Account acc) {

        BuyerGroupMember[] existing = [SELECT Id FROM BuyerGroupMember WHERE BuyerId = :acc.Id LIMIT 1];
        if (existing != null && existing.size() > 0) {
            return;
        } else {
            BuyerGroupMember buyerGrpMem = new BuyerGroupMember();
            buyerGrpMem.BuyerId = acc.Id;
            buyerGrpMem.BuyerGroupId = '0ZIcX0000001IqvWAE';
            insert buyerGrpMem;
        }
    }

    //Modify existing checkout component to conditionally render Address entry form ----------
    private static Id CreateBillToShipTO(Account acc){
        Bill_To_Ship_To__c BTST = new Bill_To_Ship_To__c();
        BTST.Account__c = acc.id;
        BTST.Primary_Bill_To__c = true;
        BTST.Primary_Ship_To__c = true;
        BTST.Country__c = 'United States';
        BTST.Street_1__c = '430 Heavener Court';
        BTST.Street_2__c = 'A Block';
        BTST.City__c = 'Garden City';
        BTST.State__c = 'New York';
        BTST.Zip_Postal_Code__c = '11530';
        insert BTST;

        return BTST.Id;
    }

    private static void updateAccountRequiredDatas(Id BTSTId, Account Acc){
        Acc.Primary_Bill_To__c = BTSTId;
        Acc.Primary_Ship_To__c = BTSTId;
        Acc.Product_Family__c	= 'Jet'; // Ask ISW
        Acc.Product_Line__c = 'Jet Reports'; //Remove and test it as it is being handled in CreateCPQ class
        Acc.Payment_Terms__c = 'Net 30'; // Ask ISW
        Acc.Legal_Entity__c = 'a6E2S0000005RddUAE';
        Acc.BMI_SF_NS__NetSuiteID__c = '14550713';

        //Modify existing checkout component to conditionally render Address entry form ----------
        Acc.BillingStreet = '430 Heavener Court';
        Acc.BillingCity = 'Garden City';
        Acc.BillingState = 'New York';
        Acc.BillingPostalCode = '11530';
        Acc.BillingCountry = 'United States';
        Acc.ShippingStreet = '430 Heavener Court';
        Acc.ShippingCity = 'Garden City';
        Acc.ShippingState = 'New York';
        Acc.ShippingPostalCode = '11530';
        Acc.ShippingCountry = 'United States';
        system.debug('Acc: ' + Acc);
        update acc;
    }

    //Remove this and test out flow.
    private static void createContactPointAddress(Account acc) {
        ContactPointAddress CPA = new ContactPointAddress();
        CPA.Name = acc.Name + 'Shipping';
        CPA.ParentId = acc.Id;
        CPA.AddressType = 'Shipping';
        CPA.City = 'Garden City';
        CPA.Country = 'United States';
        CPA.PostalCode = '11530';
        CPA.State = 'New York';
        CPA.Street = '430 Heavener Court';
        insert CPA;

    }

    @AuraEnabled
    public static Map<String, Object> verifyRecaptcha(String token) {
        Map<String, Object> responseMap = new Map<String, Object>{'success' => false};

        if (String.isBlank(token)) {
            responseMap.put('message', 'Missing token');
            return responseMap;
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://www.google.com/recaptcha/api/siteverify');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');

        String secretKey = '6LdGFOErAAAAAE1iTFdmRIKKgge5ObLhAv8fPWiH'; // store securely!
        req.setBody('secret=' + EncodingUtil.urlEncode(secretKey, 'UTF-8') +
                    '&response=' + EncodingUtil.urlEncode(token, 'UTF-8'));

        Http http = new Http();
        HttpResponse res = http.send(req);

        if (res.getStatusCode() == 200) {
            Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            responseMap.put('success', parsed.get('success'));
            responseMap.put('parsed', parsed);
        } else {
            responseMap.put('message', 'HTTP error: ' + res.getStatusCode());
        }

        return responseMap;
    }
}