public without sharing class ISW_SelfRegistrationProcess {
    
    public class SignUpWrapper {
        @AuraEnabled public String firstName {get;set;}
        @AuraEnabled public String lastName {get;set;}
        @AuraEnabled public String email {get;set;}
        @AuraEnabled public String companyName {get;set;}
        @AuraEnabled public String cartId {get;set;} 
    }

    @AuraEnabled
    public static String registerUser(SignUpWrapper data) {

        system.debug('Form Data: ' + data);

        System.Domain domain = System.DomainParser.parse(URL.getOrgDomainUrl());
        String sfInstance = domain.getSandboxName() == null ? '' : '.' + domain.getSandboxName();

        String fName = data.firstName;
        String lName = data.lastName;
        String email = data.email;
        String companyName = data.companyName;
        String cartId = data.cartId;
        //String cartItemsString = data.cartItems;
        String requestString = JSON.serialize(data);
        system.debug('requestString: ' + requestString);
                
        String returnString = '';
        String result = '';
        String status = '';
        Contact pCon = new Contact();        
        User pUser = new User();
        Account pAcc = new Account();
        String emailDomain = email.split('@').get(1);
        system.debug('Email Domain: '+emailDomain);
        
        Map<Id, Account> customerAccMap = new Map<Id, Account>(
            [
                SELECT
                Id,
                Name,
                Email_Domain__c,
                Type,
                Allbound_Status__c,
                RecordTypeId, 
                RecordType.Name,                 
                DNBConnect__D_B_Connect_Company_Profile__c,
                DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c 
                FROM Account
                WHERE RecordType.Name = 'Account' 
                AND (
                    DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c = :emailDomain OR
                    Email_Domain__c = :emailDomain
                )
            ]
        );
        system.debug('customerAccMap: ' + customerAccMap); 
        
        Map<Id, Contact> conMap = new Map<Id, Contact>(
            [
                SELECT
                Id,
                FirstName,
                LastName,
                AccountId,
                Account.Website,
                Account.Account_Hold__c,
                Account.Credit_Hold__c,
                Account.Support_Hold__c,
                Account.Allbound_Status__c, 
                Account.RecordTypeId, 
                Account.RecordType.Name,
                Account.Type, 
                Account.DNBConnect__D_B_Connect_Company_Profile__c,
                Account.DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c, 
                Account.Email_Domain__c, 
                Email,
                Invoice_Delivery__c, 
                Support__c, 
                Support_Portal_Contact__c 
                FROM Contact
                WHERE Email = :email
            ]
        );
        system.debug('conMap: ' + conMap);
        
        Map<Id, User> usrMap = new Map<Id, User>(
            [
                SELECT 
                Id, 
                ContactId, 
                AccountId, 
                IsActive, 
                Account.Allbound_Status__c, 
                Account.RecordTypeId, 
                Account.RecordType.Name,
                Account.DNBConnect__D_B_Connect_Company_Profile__c,
                Account.DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c, 
                Account.Email_Domain__c, 
                Contact.Invoice_Delivery__c, 
                Contact.Support__c, 
                Contact.Support_Portal_Contact__c,
                Contact.AccountId 
                FROM User
                WHERE Contact.Email = :email
                AND User_License__c like '%Customer Community%'
                ORDER BY CreatedDate DESC
            ]
        );
        system.debug('usrMap: ' + usrMap);
                
        if (usrMap.size() > 1) {
            returnString = multipleRecordsAdditionalCheck(usrMap, 'USER', emailDomain, sfInstance,cartId); 
        } else if (usrMap.size() == 1) {
            pUser = usrMap.values()[0];
            //returnString = createResponse(pUser.ContactId, pUser.Id, pUser.AccountId, 'User_Exists');
            returnString = 'User_Exists';
        } else if (conMap.size() > 1) {
            returnString = multipleRecordsAdditionalCheck(conMap, 'CONTACT', emailDomain, sfInstance,cartId); 
        } else if (conMap.size() == 1) {
            pCon = conMap.values()[0];            
            returnString = userCheck(pCon, sfInstance,cartId);             
        } else if (customerAccMap.size() == 1) { //Create Contact if Account exists based on Email domain
            result = 'No_Contact';
            pAcc = customerAccMap.values()[0];
            
            if(pAcc.Id != null) {   
                //Create Contact
                Contact pContact = createContact(pAcc, pCon, fName, lName, email);
                
                createUserCreationEvent(pContact,cartId,sfInstance);
                result = 'User_Created';
            }
            
            //returnString = createResponse(pUser.ContactId, pUser.Id, pAcc.Id, result);
            returnString = result;
        } else {
            //Create Account
            pAcc = createAccount(pAcc,emailDomain, companyName);
            
            //Create Contact
            pCon = createContact(pAcc, pCon, fName, lName, email);
            
            createUserCreationEvent(pCon,cartId,sfInstance);
            result = 'User_Created';

            //returnString = createResponse(pUser.ContactId, pUser.Id, pAcc.Id, result);
            returnString = result;

        }
        
        if(returnString.contains('User_Exists') || returnString.contains('User_Created'))
            status = 'Success';
        else
            status = 'Failure';        
         
        //insertApexLog('B2B Commerce', 'Salesforce', 'User', pUser.Id, requestString, returnString, status);
        //insertIntegrationEvent(pUser.Id);
        
        return returnString;
    }
    
    private static String multipleRecordsAdditionalCheck(Map<Id, SObject> sObjMap, String type, String emailDomain, String sfInstance, String cartId){
        Integer partnerCount = 0;
        Integer invoiceDeliveryCount = 0;
        Integer supportCount = 0;
        Contact partnerContact = new Contact();
        Contact invoiceDeliveryContact = new Contact();
        Contact supportContact = new Contact();
        String returnString = '';
        
        if(type == 'USER'){
        	List<User> usrList = (List<User>)sObjMap.values();
            
            for (User usr : usrList) {
                if(usr.Account.Allbound_Status__c == 'Active' && usr.Account.RecordType.Name == 'Partner' 
                   && (usr.Account.DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c == emailDomain || usr.Account.Email_Domain__c == emailDomain)){
                    partnerCount++;
                    partnerContact = usr.Contact;                    
                }
                
                if(usr.Contact.Invoice_Delivery__c){
                    invoiceDeliveryCount++;
                    invoiceDeliveryContact = usr.Contact;                    
                }
                
                if(usr.Contact.Support__c){
                    supportCount++;
                    supportContact = usr.Contact;                    
                }                
         	}
        }
        
        if(type == 'CONTACT'){
            List<Contact> conList = (List<Contact>)sObjMap.values();
            
            for (Contact con : conList) {
                if(con.Account.Allbound_Status__c == 'Active' && con.Account.RecordType.Name == 'Partner' 
                   && (con.Account.DNBConnect__D_B_Connect_Company_Profile__r.organization_website_address_domain_1__c == emailDomain || con.Account.Email_Domain__c == emailDomain)){
                    partnerCount++;
                    partnerContact = con;                    
                }
                
                if(con.Invoice_Delivery__c){
                    invoiceDeliveryCount++;
                    invoiceDeliveryContact = con;                    
                }
                
                if(con.Support__c){
                    supportCount++;
                    supportContact = con;                    
                }                
         	}
        }
        
        if(partnerCount == 1){
            returnString = userCheck(partnerContact, sfInstance,cartId);
        }else if(invoiceDeliveryCount == 1){
            returnString = userCheck(invoiceDeliveryContact, sfInstance,cartId);
        }else if(supportCount == 1){
            returnString = userCheck(supportContact, sfInstance,cartId);                
        }else{
            //returnString = createResponse('', '', '', 'Multiple_Records');
            returnString = 'Multiple_Records';
        }
        
        return returnString;
    }
        
    private static String userCheck(Contact con, String sfInstance,String cartId){
        User pUser = new User();
        String result;
        String returnString;
                
        for (User u : [
            SELECT Id, ContactId, IsActive
            FROM User
            WHERE ContactId = :con.Id
        ]) {
            pUser = u;
        }
        
        if (pUser.Id == null) {
            //Create User

            //createUser(pUser, con, sfInstance);
            createUserCreationEvent(con,cartId,sfInstance);          
            result = 'User_Created';
        } else {
            result = 'User_Exists';
        }
        
        //return returnString = createResponse(con.Id, pUser.Id, con.AccountId, result);  
        return result;            
    }
    
    private static String createResponse(String contactId, String userId, String accountId, String result){
        String response =
            '{"contactId":"' + contactId +
            '","userId":"' + userId +
            '","accountId":"' + accountId +
            '","result":"' + result +
            '"}';

        system.debug('response: ' + response);
        
        return response;
    }
    
   

    private static Account createAccount(Account pAcc, String emailDomain, String companyName){

        Id recordTypeId = Schema.SObjectType.Account.getRecordTypeInfosByName().get('Account').getRecordTypeId();

        pAcc.Name = companyName;
        pAcc.Email_Domain__c = emailDomain;
        pAcc.Type = 'Customer';
        pAcc.RecordTypeId = recordTypeId;
        pAcc.AccountSource = 'Website';
        pAcc.CurrencyIsoCode = 'USD';

        pAcc.Product_Family__c	= 'Jet';
        pAcc.Product_Line__c = 'Jet Reports';

        pAcc.Payment_Terms__c = 'Net 30';
        pAcc.Legal_Entity__c = 'a6E2S0000005TVOUA2';
        //pAcc.Primary_Bill_To__c = 'a2R4U000008KTfUUAW';
        //pAcc.Primary_Ship_To__c = 'a2R4U000008KTfUUAW';
        pAcc.BMI_SF_NS__NetSuiteID__c = '14550713';

        system.debug('pAcc: ' + pAcc);
        
        insert pAcc;

        createBuyerAccount(pAcc);
        createBuyerGroupMember(pAcc);
        CreateBillToShipTO(pAcc);
        createContactPointAddress(pAcc);
      
        return pAcc;
    }

    private static void createBuyerAccount(Account acc) {

        BuyerAccount buyAcc = new BuyerAccount();
        buyAcc.Name = acc.Name;
        buyAcc.BuyerId = acc.Id;
        buyAcc.IsActive = true;
        insert buyAcc;
    }

    private static void createBuyerGroupMember(Account acc) {
        BuyerGroupMember buyerGrpMem = new BuyerGroupMember();
        buyerGrpMem.BuyerId = acc.Id;
        buyerGrpMem.BuyerGroupId = '0ZIcX0000001IqvWAE';
        insert buyerGrpMem;
    }
    Private static void CreateBillToShipTO(Account acc){
        Bill_To_Ship_To__c BTST = new Bill_To_Ship_To__c();
        BTST.Account__c = acc.id;
        BTST.Primary_Bill_To__c = true;
        BTST.Primary_Ship_To__c = true;
        BTST.Country__c = 'United States';
        BTST.Street_1__c = '2478 Milford Street';
        BTST.Street_2__c = '4852 Bird Street';
        BTST.City__c = 'Woodsville';
        BTST.State__c = 'New Hampshire';
        BTST.Zip_Postal_Code__c = '03785';
        insert BTST;
    }

    private static void createContactPointAddress(Account acc) {
        ContactPointAddress CPA = new ContactPointAddress();
        CPA.Name = acc.Name + 'Shipping';
        CPA.ParentId = acc.Id;
        CPA.AddressType = 'Shipping';
        CPA.City = 'Dallas';
        CPA.Country = 'US';
        CPA.PostalCode = '75252';
        CPA.State = 'TX';
        CPA.Street = '7421 Frankfors road';
        insert CPA;

    }
    private static Contact createContact(Account pAcc, Contact pContact, String fName, String lName, String email){
        pContact.AccountId = pAcc.Id;
        pContact.FirstName = fName;
        pContact.LastName = lName;
        pContact.Email = email;
        pContact.Create_Customer_User__c = true;
        
        system.debug('pContact: ' + pContact);
        insert pContact;
        
        /*return [SELECT Id, FirstName, LastName, AccountId, Account.Website, Account.Account_Hold__c, Account.Credit_Hold__c, Account.Support_Hold__c, Account.Allbound_Status__c, Account.Type, Email, Invoice_Delivery__c
                FROM Contact WHERE Id = :pContact.Id];*/
        return pContact;

    }
    
    private static void createUser(User pUser, Contact pCon, String sfInstance){
        pUser.Alias =
            pCon.FirstName.left(2) +
            pcon.LastName.left(2) +
            Math.random().toString().right(4);
        pUser.CommunityNickname = pUser.Alias + Math.random().toString().right(4);
        pUser.ContactId = pCon.Id;
        pUser.Email = pCon.Email;
        pUser.IsActive = true;
        pUser.FirstName = pCon.FirstName;
        pUser.LastName = pCon.LastName;        
        pUser.UserName = pCon.Email + sfInstance;
        pUser.TimeZoneSidKey = 'America/New_York';
        pUser.LocaleSidKey = 'en_US';
        pUser.EmailEncodingKey = 'ISO-8859-1';
        pUser.LanguageLocaleKey = 'en_US';
        pUser.ProfileId = '00e2S000000G6WYQA0';
        pUser.Is_User_Created_from_B2B_Commerce__c = true;
        //pUser.FederationIdentifier = pCon.Email;        
        //pUser.ProfileId = '00e2S000000G6WYQA0'; //Insight Customer Community Plus Login User
        
        // if (pCon.Account.Type == 'Customer')
        //     pUser.ProfileId = '00e2S000000G6WYQA0'; //Insight Customer Community Plus Login User
        
        // if (pCon.Account.Type == 'Partner' || pCon.Account.Type == 'Distributor')
        //     pUser.ProfileId = '00e2S000000G6WnQAK'; //Insight Customer Community Plus Partner Login User
        
        // if (pCon.Account.Type == 'Prospect')
        //     pUser.ProfileId = '00e2S000000G6WiQAK'; //Insight Customer Community Plus Login (Prospect)
        
        //pUser.AccountId = pCon.AccountId; //Field is not writeable
        //pUser.UserType = 'PowerCustomerSuccess'; //Field is not writeable
        //pUser.IsPortalEnabled = true; //Field is not writeable 

        system.debug('pUser: ' + pUser);
        
        insert pUser;
    }  


    // @InvocableMethod(label='Create B2B User' description='Creates a B2B User for the given Contact Id and Cart Items')
    // public static void createUserForFlow(List<Id> contactIds) {
    
    //     if (contactIds.isEmpty()) return;
    
    //     String sfInstance = getSFInstance();
    
    //     // ✅ Query Contacts once
    //     Map<Id, Contact> contactMap = new Map<Id, Contact>(
    //         [SELECT Id, FirstName, LastName, Email, AccountId 
    //          FROM Contact 
    //          WHERE Id IN :contactIds]
    //     );
    
    //     List<User> usersToInsert = new List<User>();
    
    //     for (Id conId : contactIds) {
    //         Contact cont = contactMap.get(conId);
    //         if (cont != null) {

    //             User usr = createUserAsynch(cont, sfInstance );
    
    //             if (usr != null) {
    //                 usersToInsert.add(usr);
    //             }
    //         }
    //     }
    
    //     if (!usersToInsert.isEmpty()) {
    //         insert usersToInsert;

    //         List<Id> userIds = new List<Id>();
    //         for(User usr: usersToInsert) {
    //             userIds.add(usr.Id);
    //         }

    //         List<User> users = [SELECT Id, ContactId, Contact.Email,AccountId FROM User WHERE Id IN :userIds];

    //         assignPermissionSets(users);
    //         syncCartWithUser(userIds);
    //     }
    // }

    // public static void  assignPermissionSets(List<User> users) {
    //     List<PermissionSetAssignment> permissionSetAssignments = new List<PermissionSetAssignment>();
    //     PermissionSet permSet = [SELECT Id,Name FROM PermissionSet WHERE Name = 'B2BBuyer' LIMIT 1];
    //     for (User usr : users) {
    //         PermissionSetAssignment psa = new PermissionSetAssignment();
    //         psa.AssigneeId = usr.Id;
    //         psa.PermissionSetId = permSet.Id;
    //         permissionSetAssignments.add(psa);
    //     }

    //     if(!permissionSetAssignments.isEmpty()) {
    //         insert permissionSetAssignments;
    //     }
    // }

    @InvocableMethod(label='Preserve Cart' description='Preserves the Cart and Cart Items for the given User')
    public static void preserveCart(List<Id> userIds) {

        linkCartWithUser(userIds);
    }

    @future(callout=true)
    public static void linkCartWithUser(List<Id> userIds) {

        List<User> users = [SELECT Id, ContactId, Contact.Email,AccountId,CartId__c FROM User WHERE Id IN :userIds];

        for(User usr: users) {
            linkCart(usr);
        }
    }
    
    public static void linkCart(User usr) {

        List<WebCart> commerceCart = [SELECT Id,WebStoreId, CustomerEmail__c,AccountId,OwnerId FROM WebCart WHERE Id =: usr.CartId__c OR CustomerEmail__c = :usr.Contact.Email LIMIT 1];

        if(commerceCart.size() > 0) {
            commerceCart[0].AccountId = usr.AccountId;
            commerceCart[0].OwnerId = usr.Id;
            update commerceCart;

            //updateCartStatus(commerceCart[0].Id,commerceCart[0].WebStoreId);
        }

    }

    private static void updateCartStatus(String cartId,String webStoreId) {

        String baseUrl = URL.getOrgDomainUrl().toExternalForm();
        String runtimeUrl = baseUrl + '/services/data/v64.0/commerce/webstores/' + webStoreId + '/carts/' + cartId + 'messages/actions/set-visibility';
        system.debug('runtimeUrl: ' + runtimeUrl);
        system.debug('cartId: ' + cartId);
        system.debug('webStoreId:'+webStoreId);

        HttpRequest request = new HttpRequest();
        request.setEndpoint(runtimeUrl);
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/json');
        request.setHeader('Authorization', 'Bearer ' + UserInfo.getSessionId());
        Map<String, Object> payload = new Map<String, Object>{
            'visibility' => true
        };
        request.setBody(JSON.serialize(payload));

        system.debug('payload: ' + payload);
        system.debug('request: ' + request);

        Http http = new Http();
        HttpResponse response = http.send(request);
        system.debug('response: ' + response);
    }

    public static String getSFInstance() {

        System.Domain domain = System.DomainParser.parse(URL.getOrgDomainUrl());
        String sfInstance = domain.getSandboxName() == null ? '' : '.' + domain.getSandboxName();

        return sfInstance;
    }
    
    private static User createUserAsynch(Contact cont,String sfInstance){
        User pUser = new User();
        pUser.Alias =
        cont.FirstName.left(2) +
        cont.LastName.left(2) +
            Math.random().toString().right(4);
        pUser.CommunityNickname = pUser.Alias + Math.random().toString().right(4);
        pUser.ContactId = cont.Id;
        pUser.Email = cont.Email;
        pUser.IsActive = true;
        pUser.FirstName = cont.FirstName;
        pUser.LastName = cont.LastName;        
        pUser.UserName = cont.Email + sfInstance;
        pUser.TimeZoneSidKey = 'America/New_York';
        pUser.LocaleSidKey = 'en_US';
        pUser.EmailEncodingKey = 'ISO-8859-1';
        pUser.LanguageLocaleKey = 'en_US';
        pUser.ProfileId = '00e2S000000G6WYQA0';
        pUser.Is_User_Created_from_B2B_Commerce__c = true;
        //pUser.Cart_Payload__c = carItems;
        //pUser.FederationIdentifier = pCon.Email;        
        //pUser.ProfileId = '00e2S000000G6WYQA0'; //Insight Customer Community Plus Login User
        
        // if (pCon.Account.Type == 'Customer')
        //     pUser.ProfileId = '00e2S000000G6WYQA0'; //Insight Customer Community Plus Login User
        
        // if (pCon.Account.Type == 'Partner' || pCon.Account.Type == 'Distributor')
        //     pUser.ProfileId = '00e2S000000G6WnQAK'; //Insight Customer Community Plus Partner Login User
        
        // if (pCon.Account.Type == 'Prospect')
        //     pUser.ProfileId = '00e2S000000G6WiQAK'; //Insight Customer Community Plus Login (Prospect)
        
        //pUser.AccountId = pCon.AccountId; //Field is not writeable
        //pUser.UserType = 'PowerCustomerSuccess'; //Field is not writeable
        //pUser.IsPortalEnabled = true; //Field is not writeable 

        system.debug('pUser: ' + pUser);
        
        return pUser;
    }
    
    @future
    private static void insertApexLog(String lSource, String lTarget, String lObject, String lRecordId, String requestString, String lMessage, String lStatus) {
        Apex_Integration_Log__c ail = new Apex_Integration_Log__c();
        ail.Source__c = lSource;
        ail.Target__c = lTarget;
        ail.Object__c = lObject;
        ail.Record_Id__c = lRecordId;
        ail.Message__c = 'Request we received: \n' + requestString + '\n\nResponse we sent: \n' + lMessage;
        ail.Status__c = lStatus;

        system.debug('ail: ' + ail);
        insert ail;
    }

    private static void insertIntegrationEvent(String userId) {
        Integration_Event__c inEv = new Integration_Event__c();
        inEv.Action__c = 'Insert';
        inEv.Object__c = 'User';
        inEv.Source__c = 'Salesforce';
        inEv.Source_Id__c = userId;
        inEv.Target__c = 'Platform';
        inEv.Status__c = 'New';

        system.debug('inEv: ' + inEv);
        insert inEv;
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

    // public static void createUserCreationEvent(String contactId) {
    //     // Create an instance of the platform event
    //     Create_B2B_User__e event = new Create_B2B_User__e(
    //         ContactId__c = contactId
    //     );
    
    //     // Publish the event using the EventBus
    //     Database.SaveResult result = EventBus.publish(event);
    
    //     // Optional: handle publish results
    //     if (!result.isSuccess()) {
    //         for (Database.Error err : result.getErrors()) {
    //             System.debug('Error publishing event: ' + err.getMessage());
    //         }
    //     } else {
    //         System.debug('Event published successfully!');
    //     }
    // }

    public static void createUserCreationEvent(Contact cont,String cartId, String sfInstance) {
    
        // Create the event payload — make sure your platform event has a Text(131072) field for this
        String alias = cont.FirstName.left(2) + cont.LastName.left(2) + Math.random().toString().right(4);
        String nickname = alias + Math.random().toString().right(4);

        Create_B2B_User__e event = new Create_B2B_User__e(
            ContactId__c = cont.Id,
            CartId__c = cartId,
            Username__c = cont.Email + sfInstance,
            Alias__c = alias,
            Nickname__c = nickname
        );
    
        // Publish the event
        Database.SaveResult result = EventBus.publish(event);
    
        if (!result.isSuccess()) {
            for (Database.Error err : result.getErrors()) {
                System.debug('❌ Error publishing event: ' + err.getMessage());
            }
        } else {
            System.debug('✅ Event published successfully with cartItems');
        }
    }

    @AuraEnabled
    public static List<WebCart> updateCartEmail(String email, String cartId) {
        System.debug('=== updateEmail START ===');
        System.debug('Input - Email: ' + email + ', CartId: ' + cartId);
        
        List<WebCart> cartDet = [SELECT Id, CustomerEmail__c FROM WebCart WHERE Id = :cartId];
        System.debug('Found ' + cartDet.size() + ' cart(s)');

        try {
            if (!cartDet.isEmpty()) {
                System.debug('Old Email: ' + cartDet[0].CustomerEmail__c);
                cartDet[0].CustomerEmail__c = email;
                update (cartDet);
                System.debug('Email updated successfully to: ' + email);
            } else {
                System.debug('WARNING: No cart found to update');
            }
        } catch (Exception ex) {
            System.debug('ERROR updating email: ' + ex.getMessage());
            System.debug('Stack trace: ' + ex.getStackTraceString());
            throw new AuraHandledException('Failed to update cart email: ' + ex.getMessage());
        }
        
        System.debug('=== updateEmail END ===');
        return cartDet;
    }
}