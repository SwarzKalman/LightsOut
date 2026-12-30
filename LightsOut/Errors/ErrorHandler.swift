//
//  ErrorHandler.swift
//  LightsOut
//
import SwiftUI

class ErrorHandler: ObservableObject {
    @Published var currentError: DisplayError?
    @Published var postaction: (() -> Void)?
    /// Offered as a second button when set.
    @Published var removeFromList: (() -> Void)?
    
    func handle(error: DisplayError, removeFromList: (() -> Void)? = nil, postaction: (() -> Void)? = nil) {
        currentError = error
        self.removeFromList = removeFromList
        self.postaction = postaction
    }
}

struct HandleErrorsByShowingAlertViewModifier: ViewModifier {
    @StateObject var errorHandling = ErrorHandler()
    
    func body(content: Content) -> some View {
        content
            .environmentObject(errorHandling)
            .alert(item: $errorHandling.currentError) { error in
                if let removeFromList = errorHandling.removeFromList {
                    return Alert(
                        title: Text("Error"),
                        message: Text("\(error.msg)\n\nIf this display is no longer connected, you can remove it from the list."),
                        primaryButton: .default(Text("Keep"), action: {
                            errorHandling.postaction?()
                        }),
                        secondaryButton: .destructive(Text("Remove"), action: removeFromList)
                    )
                }
                return Alert(
                    title: Text("Error"),
                    message: Text(error.msg),
                    dismissButton: .default(Text("OK"), action: {
                        errorHandling.postaction?()
                    })
                )
            }
    }
}

extension View {
    func withErrorHandling() -> some View {
        modifier(HandleErrorsByShowingAlertViewModifier())
    }
}
