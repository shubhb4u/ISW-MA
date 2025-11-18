/**
 * @description Helper class for NetSuite integration via Boomi REST endpoints
 * @author Daniel Lockley
 * @date 2025
 */
public with sharing class NetSuiteIntegrationHelper {
	// Named Credential name (configurable per environment)
	private static final String NETSUITE_NAMED_CREDENTIAL = 'NetSuite_Integration';

	/**
	 * @description Sends Account records to NetSuite asynchronously
	 * @param accountIds Set of Account IDs to send
	 */
	public static void sendAccountsToNetSuite(Set<Id> accountIds) {
		if (accountIds == null || accountIds.isEmpty()) {
			return;
		}

		// Query all required Account data with relationships
		List<Account> accounts = queryAccounts(accountIds);

		if (!accounts.isEmpty()) {
			// Enqueue the callout job
			System.enqueueJob(
				new NetSuiteCalloutQueueable(accounts, 'Account')
			);
		}
	}

	/**
	 * @description Sends Contact records to NetSuite asynchronously
	 * @param contactIds Set of Contact IDs to send
	 */
	public static void sendContactsToNetSuite(Set<Id> contactIds) {
		if (contactIds == null || contactIds.isEmpty()) {
			return;
		}

		// Query all required Contact data with relationships
		List<Contact> contacts = queryContacts(contactIds);

		if (!contacts.isEmpty()) {
			// Enqueue the callout job
			System.enqueueJob(
				new NetSuiteCalloutQueueable(contacts, 'Contact')
			);
		}
	}

	/**
	 * @description Queries Account records with all required relationships
	 * @param accountIds Set of Account IDs
	 * @return List of Account records with relationships
	 */
	private static List<Account> queryAccounts(Set<Id> accountIds) {
		return [
			SELECT
				Id,
				Name,
				Type,
				ParentId,
				Phone,
				Website,
				Industry,
				AnnualRevenue,
				NumberOfEmployees,
				Description,
				CurrencyIsoCode,
				BMI_SF_NS__NetSuiteID__c,
				Customer_Agreement_Date__c,
				Original_Customer_Code__c,
				PO_Required__c,
				Sales_Geo__c,
				Promo_Account__c,
				Current_License_Id__c,
				Support_Hold__c,
				Credit_Hold__c,
				Test_Account__c,
				Sage_ID__c,
				Customer_Health_Score__c,
				Payment_Terms__c,
				AVA_MAPPER__Business_Identification_Number__c,
				Legal_Entity__c,
				Disable_Invoice_Email_Notification__c,
				Disable_Statement_Email_Notification__c,
				eInvoice_address__c,
				eInvoice_operator__c,
				Account_on_Platform__c,
				Owner.Name,
				Owner.NetSuite_ID__c,
				Legal_Entity__r.NetsuiteID__c,
				(
					SELECT
						Id,
						City__c,
						Country__c,
						Primary_Bill_To__c,
						Primary_Ship_To__c,
						State__c,
						Street_1__c,
						Street_2__c,
						Zip_Postal_Code__c,
						Account__r.VAT_Registration_Number__c
					FROM Bill_To_Ship_To__r
					WHERE Primary_Bill_To__c = TRUE OR Primary_Ship_To__c = TRUE
					LIMIT 1
				)
			FROM Account
			WHERE Id IN :accountIds
		];
	}

	/**
	 * @description Queries Contact records with all required relationships
	 * @param contactIds Set of Contact IDs
	 * @return List of Contact records with relationships
	 */
	private static List<Contact> queryContacts(Set<Id> contactIds) {
		return [
			SELECT
				Id,
				AccountId,
				LastName,
				FirstName,
				Salutation,
				Name,
				MailingStreet,
				MailingCity,
				MailingState,
				MailingPostalCode,
				MailingCountry,
				Phone,
				Fax,
				MobilePhone,
				Email,
				Title,
				Department,
				BMI_SF_NS__NetSuiteID__c,
				Billing__c,
				No_Longer_With_Company__c,
				Primary__c,
				Services__c,
				Support__c,
				Keys_Contact__c,
				Invoice_Delivery__c,
				Technical_Contact__c,
				Account.Entity__c,
				Account.Legal_Entity__c,
				Account.Legal_Entity__r.NetsuiteID__c
			FROM Contact
			WHERE Id IN :contactIds
		];
	}

	/**
	 * @description Generates XML payload for Account record
	 * @param acc Account record with relationships
	 * @return XML string
	 */
	public static String generateAccountXML(Account acc) {
		Dom.Document doc = new Dom.Document();

		// Root element
		Dom.XmlNode root = doc.createRootElement('Account', null, null);

		// Add basic fields
		addElement(root, 'Id', acc.Id);
		addElement(root, 'Name', acc.Name);
		addElement(root, 'Type', acc.Type);
		addElement(root, 'ParentId', acc.ParentId);
		addElement(root, 'Phone', acc.Phone);
		addElement(root, 'Website', acc.Website);
		addElement(root, 'Industry', acc.Industry);
		addElement(root, 'AnnualRevenue', acc.AnnualRevenue);
		addElement(root, 'NumberOfEmployees', acc.NumberOfEmployees);
		addElement(root, 'Description', acc.Description);
		addElement(root, 'CurrencyIsoCode', acc.CurrencyIsoCode);

		// Add custom fields
		addElement(
			root,
			'BMI_SF_NS__NetSuiteID__c',
			acc.BMI_SF_NS__NetSuiteID__c
		);
		addElement(
			root,
			'Customer_Agreement_Date__c',
			acc.Customer_Agreement_Date__c
		);
		addElement(
			root,
			'Original_Customer_Code__c',
			acc.Original_Customer_Code__c
		);
		addElement(root, 'PO_Required__c', acc.PO_Required__c);
		addElement(root, 'Sales_Geo__c', acc.Sales_Geo__c);
		addElement(root, 'Promo_Account__c', acc.Promo_Account__c);
		addElement(root, 'Current_License_Id__c', acc.Current_License_Id__c);
		addElement(root, 'Support_Hold__c', acc.Support_Hold__c);
		addElement(root, 'Credit_Hold__c', acc.Credit_Hold__c);
		addElement(root, 'Test_Account__c', acc.Test_Account__c);
		addElement(root, 'Sage_ID__c', acc.Sage_ID__c);
		addElement(
			root,
			'Customer_Health_Score__c',
			acc.Customer_Health_Score__c
		);
		addElement(root, 'Payment_Terms__c', acc.Payment_Terms__c);
		addElement(
			root,
			'AVA_MAPPER__Business_Identification_Number__c',
			acc.AVA_MAPPER__Business_Identification_Number__c
		);
		addElement(root, 'Legal_Entity__c', acc.Legal_Entity__c);
		addElement(
			root,
			'Disable_Invoice_Email_Notification__c',
			acc.Disable_Invoice_Email_Notification__c
		);
		addElement(
			root,
			'Disable_Statement_Email_Notification__c',
			acc.Disable_Statement_Email_Notification__c
		);
		addElement(root, 'eInvoice_address__c', acc.eInvoice_address__c);
		addElement(root, 'eInvoice_operator__c', acc.eInvoice_operator__c);
		addElement(root, 'Account_on_Platform__c', acc.Account_on_Platform__c);

		// Add Bill_To_Ship_To relationship
		List<Bill_To_Ship_To__c> billToShipToList = (List<Bill_To_Ship_To__c>) acc.getSObjects(
			'Bill_To_Ship_To__r'
		);
		if (billToShipToList != null && !billToShipToList.isEmpty()) {
			Dom.XmlNode billToShipToParent = root.addChildElement(
				'Bill_To_Ship_To__r',
				null,
				null
			);
			Dom.XmlNode billToShipToNode = billToShipToParent.addChildElement(
				'Bill_To_Ship_To__c',
				null,
				null
			);

			Bill_To_Ship_To__c billToShipTo = billToShipToList[0];
			addElement(billToShipToNode, 'City__c', billToShipTo.City__c);
			addElement(billToShipToNode, 'Country__c', billToShipTo.Country__c);
			addElement(
				billToShipToNode,
				'Primary_Bill_To__c',
				billToShipTo.Primary_Bill_To__c
			);
			addElement(
				billToShipToNode,
				'Primary_Ship_To__c',
				billToShipTo.Primary_Ship_To__c
			);
			addElement(billToShipToNode, 'State__c', billToShipTo.State__c);
			addElement(
				billToShipToNode,
				'Street_1__c',
				billToShipTo.Street_1__c
			);
			addElement(
				billToShipToNode,
				'Street_2__c',
				billToShipTo.Street_2__c
			);
			addElement(
				billToShipToNode,
				'Zip_Postal_Code__c',
				billToShipTo.Zip_Postal_Code__c
			);

			// Nested Account relationship
			SObject nestedAccountSObj = billToShipTo.getSObject('Account__r');
			String vatNumber = null;
			if (nestedAccountSObj != null) {
				vatNumber = (String) nestedAccountSObj.get(
					'VAT_Registration_Number__c'
				);
			}
			Dom.XmlNode accountRelNode = billToShipToNode.addChildElement(
				'Account__r',
				null,
				null
			);
			addElementWithNil(
				accountRelNode,
				'VAT_Registration_Number__c',
				vatNumber
			);
		}

		// Add Owner relationship
		SObject ownerSObj = acc.getSObject('Owner');
		Dom.XmlNode ownerNode = root.addChildElement('Owner', null, null);
		if (ownerSObj != null) {
			addElement(ownerNode, 'Name', ownerSObj.get('Name'));
			addElementWithNil(
				ownerNode,
				'NetSuite_ID__c',
				ownerSObj.get('NetSuite_ID__c')
			);
		} else {
			addElement(ownerNode, 'Name', null);
			addElementWithNil(ownerNode, 'NetSuite_ID__c', null);
		}

		// Add Legal Entity relationship
		SObject legalEntitySObj = acc.getSObject('Legal_Entity__r');
		Dom.XmlNode legalEntityNode = root.addChildElement(
			'Legal_Entity__r',
			null,
			null
		);
		if (legalEntitySObj != null) {
			addElement(
				legalEntityNode,
				'NetsuiteID__c',
				legalEntitySObj.get('NetsuiteID__c')
			);
		} else {
			addElement(legalEntityNode, 'NetsuiteID__c', null);
		}

		return doc.toXmlString();
	}

	/**
	 * @description Generates XML payload for Contact record
	 * @param con Contact record with relationships
	 * @return XML string
	 */
	public static String generateContactXML(Contact con) {
		Dom.Document doc = new Dom.Document();

		// Root element
		Dom.XmlNode root = doc.createRootElement('Contact', null, null);

		// Add basic fields
		addElement(root, 'Id', con.Id);
		addElement(root, 'AccountId', con.AccountId);
		addElement(root, 'LastName', con.LastName);
		addElement(root, 'FirstName', con.FirstName);
		addElement(root, 'Salutation', con.Salutation);
		addElement(root, 'Name', con.Name);
		addElement(root, 'MailingStreet', con.MailingStreet);
		addElement(root, 'MailingCity', con.MailingCity);
		addElement(root, 'MailingState', con.MailingState);
		addElement(root, 'MailingPostalCode', con.MailingPostalCode);
		addElement(root, 'MailingCountry', con.MailingCountry);
		addElement(root, 'Phone', con.Phone);
		addElement(root, 'Fax', con.Fax);
		addElement(root, 'MobilePhone', con.MobilePhone);
		addElement(root, 'Email', con.Email);
		addElement(root, 'Title', con.Title);
		addElement(root, 'Department', con.Department);

		// Add custom fields
		addElement(
			root,
			'BMI_SF_NS__NetSuiteID__c',
			con.BMI_SF_NS__NetSuiteID__c
		);
		addElement(root, 'Billing__c', con.Billing__c);
		addElement(
			root,
			'No_Longer_With_Company__c',
			con.No_Longer_With_Company__c
		);
		addElement(root, 'Primary__c', con.Primary__c);
		addElement(root, 'Services__c', con.Services__c);
		addElement(root, 'Support__c', con.Support__c);
		addElement(root, 'Keys_Contact__c', con.Keys_Contact__c);
		addElement(root, 'Invoice_Delivery__c', con.Invoice_Delivery__c);
		addElement(root, 'Technical_Contact__c', con.Technical_Contact__c);

		// Add Account relationship
		SObject accountSObj = con.getSObject('Account');
		Dom.XmlNode accountNode = root.addChildElement('Account', null, null);
		if (accountSObj != null) {
			addElement(accountNode, 'Entity__c', accountSObj.get('Entity__c'));
			addElement(
				accountNode,
				'Legal_Entity__c',
				accountSObj.get('Legal_Entity__c')
			);

			// Add nested Legal Entity relationship
			SObject legalEntitySObj = accountSObj.getSObject('Legal_Entity__r');
			Dom.XmlNode legalEntityNode = accountNode.addChildElement(
				'Legal_Entity__r',
				null,
				null
			);
			if (legalEntitySObj != null) {
				addElement(
					legalEntityNode,
					'NetsuiteID__c',
					legalEntitySObj.get('NetsuiteID__c')
				);
			} else {
				addElement(legalEntityNode, 'NetsuiteID__c', null);
			}
		} else {
			addElement(accountNode, 'Entity__c', null);
			addElement(accountNode, 'Legal_Entity__c', null);
			Dom.XmlNode legalEntityNode = accountNode.addChildElement(
				'Legal_Entity__r',
				null,
				null
			);
			addElement(legalEntityNode, 'NetsuiteID__c', null);
		}

		return doc.toXmlString();
	}

	/**
	 * @description Makes HTTP callout to NetSuite endpoint
	 * @param endpoint The endpoint path (e.g., '/ws/simple/upsertAccountFromSFtoNS')
	 * @param xmlPayload XML string to send
	 * @return HttpResponse
	 */
	public static HttpResponse makeCallout(String endpoint, String xmlPayload) {
		HttpRequest req = new HttpRequest();
		req.setEndpoint('callout:' + NETSUITE_NAMED_CREDENTIAL + endpoint);
		req.setMethod('POST');
		req.setHeader('Content-Type', 'application/xml');
		req.setBody(xmlPayload);
		req.setTimeout(120000); // 120 seconds

		Http http = new Http();
		return http.send(req);
	}

	/**
	 * @description Logs error to Apex_Job_Error__c object
	 * @param jobName Name of the job
	 * @param objectName Name of the object (Account/Contact)
	 * @param idsWithErrors Comma-separated list of IDs with errors
	 * @param errorMessage Full error message
	 * @param errorSnippet Short error snippet
	 */
	public static void logError(
		String jobName,
		String objectName,
		String idsWithErrors,
		String errorMessage,
		String errorSnippet
	) {
		try {
			Apex_Job_Error__c error = new Apex_Job_Error__c();
			error.Job_Name__c = jobName;
			error.Object_Name__c = objectName;
			error.Ids_With_Errors__c = idsWithErrors;
			error.Error_Message__c = errorMessage?.left(131072);
			error.Error_Snippet__c = errorSnippet?.left(255);

			insert error;
		} catch (Exception e) {
			System.debug(
				LoggingLevel.ERROR,
				'Failed to log error: ' + e.getMessage()
			);
		}
	}

	/**
	 * @description Helper method to add XML element with value - formats dates as yyyy-MM-dd
	 * @param parent Parent XML node
	 * @param elementName Name of the element
	 * @param value Value to add
	 */
	private static void addElement(
		Dom.XmlNode parent,
		String elementName,
		Object value
	) {
		Dom.XmlNode element = parent.addChildElement(elementName, null, null);
		if (value != null) {
			String textValue = String.valueOf(value);

			// Format date fields: "2025-11-06 00:00:00" becomes "2025-11-06"
			if (textValue.contains(' ') && textValue.length() == 19) {
				textValue = textValue.substring(0, 10);
			}

			element.addTextNode(textValue);
		}
	}

	/**
	 * @description Helper method to add XML element with nil attribute if null
	 * @param parent Parent XML node
	 * @param elementName Name of the element
	 * @param value Value to add
	 */
	private static void addElementWithNil(
		Dom.XmlNode parent,
		String elementName,
		Object value
	) {
		Dom.XmlNode element = parent.addChildElement(elementName, null, null);
		if (value == null) {
			element.setAttribute('nil', 'true');
		} else {
			String textValue = String.valueOf(value);

			// Format date fields: "2025-11-06 00:00:00" becomes "2025-11-06"
			if (textValue.contains(' ') && textValue.length() == 19) {
				textValue = textValue.substring(0, 10);
			}

			element.addTextNode(textValue);
		}
	}

	/**
	 * @description Gets the Named Credential name for NetSuite integration
	 * @return Named Credential name
	 */
	public static String getNamedCredential() {
		return NETSUITE_NAMED_CREDENTIAL;
	}

	/**
	 * @description Gets the endpoint path for Account integration
	 * @return Endpoint path
	 */
	public static String getAccountEndpoint() {
		return '/ws/simple/upsertAccountFromSFtoNS';
	}

	/**
	 * @description Gets the endpoint path for Contact integration
	 * @return Endpoint path
	 */
	public static String getContactEndpoint() {
		return '/ws/simple/upsertContactFromSFtoNS';
	}
}