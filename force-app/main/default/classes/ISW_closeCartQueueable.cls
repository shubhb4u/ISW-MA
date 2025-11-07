public without sharing class ISW_closeCartQueueable implements Queueable {
    
    private Set<Id> cartIds;

    public ISW_closeCartQueueable(Set<Id> cartIds){
        this.cartIds = cartIds;
    }

    public void execute(QueueableContext context){

        try{
            List<WebCart> carts = [SELECT Id, Status FROM WebCart WHERE Id IN :cartIds];

            for (WebCart cart : carts) {
                cart.Status = 'Closed';
            }
            update carts;

        }catch(Exception e){
            System.debug(' Error closing carts: ' + e.getMessage());
        }
    }
}