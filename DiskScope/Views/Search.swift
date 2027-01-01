import SwiftUI
struct SearchBox:NSViewRepresentable{
    let model:Workspace
    let focus:Int
    let text:String
    final class Coordinator:NSObject,NSSearchFieldDelegate {
        let model:Workspace
        var last:Int
        var applied=""
        init(_ model:Workspace,_ last:Int){self.model=model;self.last=last}
        /// Input methods keep unconfirmed text in the field editor. Only committed text becomes the query.
        @MainActor func commit(_ field:NSSearchField){
            guard !SearchBox.composing(field) else{return}
            applied=field.stringValue
            if model.query != applied{model.query=applied}
        }
        @MainActor func controlTextDidChange(_ note:Notification){
            if let field=note.object as? NSSearchField{commit(field)}
        }
        @MainActor func controlTextDidEndEditing(_ note:Notification){
            if let field=note.object as? NSSearchField{commit(field)}
        }
        @MainActor func searchFieldDidEndSearching(_ sender:NSSearchField){commit(sender)}
    }
    @MainActor static func composing(_ field:NSSearchField)->Bool{
        (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
    }
    func makeCoordinator()->Coordinator{Coordinator(model,focus)}
    func makeNSView(context:Context)->NSSearchField{
        let field=NSSearchField(frame:.init(x:0,y:0,width:175,height:24))
        field.placeholderString=L("Search","搜索")
        field.delegate=context.coordinator
        field.sendsSearchStringImmediately=true
        field.setAccessibilityIdentifier("search")
        field.setAccessibilityLabel(L("Search","搜索"))
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return field
    }
    func updateNSView(_ field:NSSearchField,context:Context){
        // A scan update must not erase a composition. A query changed elsewhere, such as Done, still wins.
        let external=text != context.coordinator.applied
        if field.stringValue != text && (external || !Self.composing(field)){field.stringValue=text}
        context.coordinator.applied=text
        field.placeholderString=L("Search","搜索")
        if focus != context.coordinator.last{
            context.coordinator.last=focus
            DispatchQueue.main.async{[weak field] in
                guard let field else{return}
                field.window?.makeFirstResponder(field);field.selectText(nil)
            }
        }
    }
}
