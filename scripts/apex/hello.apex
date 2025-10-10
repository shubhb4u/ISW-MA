// Use .apex files to store anonymous Apex.
// You can execute anonymous Apex in VS Code by selecting the
//     apex text and running the command:
//     SFDX: Execute Anonymous Apex with Currently Selected Text
// You can also execute the entire file by running the command:
//     SFDX: Execute Anonymous Apex with Editor Contents

string tempvar = 'Enter_your_name_here';
System.debug('Hello World!');
System.debug('My name is ' + tempvar);

//Existing account/New account from ISW Central to SF
Account acc= new account();
acc.Name = 'Guest Account';
acc.Phone = '1234567890';
insert acc;

// Step 1: create new Buyer account with lookup to guest acount
BuyerAccount buyerAccount = new BuyerAccount(); 
buyerAccount.BuyerId = '001cX00000MZr1ZQAT'; 
buyerAccount.Name = 'Test Buyer Account'; 
buyerAccount.IsActive = true; 
insert buyerAccount;

//Create new contact or use existing if received from ISW Central
Contact cont = [Select id,FirstName,LastName  from contact where Id = '003cX00000QZMEnQAP'];

//Create new user and link to Contact
User u = new User(); 
u.Username = 'guest01@test.com'; 
u.Email = 'guest0101@test.com'; 
u.FirstName = cont.FirstName; 
u.LastName = cont.LastName; 
u.ContactId = '003cX00000QZMEnQAP'; 
u.ProfileId = '00e2S000000G6WYQA0'; 
u.Alias = cont.FirstName.substring(0,1) + cont.LastName.substring(0,2); 
u.TimeZoneSidKey = 'America/Los_Angeles'; 
u.EmailEncodingKey = 'UTF-8'; 
u.LocaleSidKey = 'en_US'; 
u.LanguageLocaleKey = 'en_US'; 
insert u;


// Rest, add the account to buyer group and other steps - check