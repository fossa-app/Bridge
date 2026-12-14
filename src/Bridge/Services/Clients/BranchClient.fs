namespace Fossa.Bridge.Services.Clients


open System.Threading
open System.Threading.Tasks
open Fossa.Bridge.Models
open Fossa.Bridge.Models.ApiModels
open Fossa.Bridge.Services
open System
open Fossa.Bridge.Services.UrlHelpers

type BranchClient(transport: IHttpTransport) =
    let buildUrl (queryParams: BranchQueryRequestModel) =
        let parameters =
            [
                match Option.ofObj queryParams.id with
                | Some ids when not (Seq.isEmpty ids) ->
                    for id in ids do
                        yield "id", (id: UrlPart)
                | _ -> ()
                match Option.ofObj queryParams.search with
                | Some search when not (String.IsNullOrEmpty(search)) -> yield "search", (search: UrlPart)
                | _ -> ()
                if queryParams.pageNumber.HasValue then
                    yield "pageNumber", (queryParams.pageNumber.Value: UrlPart)
                if queryParams.pageSize.HasValue then
                    yield "pageSize", (queryParams.pageSize.Value: UrlPart)
            ]

        let endpointPath, securityRequirement = Endpoints.Branches
        composeRelativeUrl endpointPath securityRequirement [] parameters

    member _.getBranchesAsync
        (query: BranchQueryRequestModel, cancellationToken: CancellationToken)
        : Task<ClientResult<PagingResponseModel<BranchRetrievalModel>>> =
        let endpointUrl, endpointSecurity = buildUrl query
        transport.GetAsync<PagingResponseModel<BranchRetrievalModel>>(endpointUrl, endpointSecurity, cancellationToken)

    member _.getBranchAsync
        (id: int64, cancellationToken: CancellationToken)
        : Task<ClientResult<BranchRetrievalModel>> =
        let endpointPath, securityRequirement = Endpoints.Branches

        let endpointUrl, endpointSecurity =
            composeRelativeUrl endpointPath securityRequirement [ UrlPart(string id) ] []

        transport.GetAsync<BranchRetrievalModel>(endpointUrl, endpointSecurity, cancellationToken)

    member _.createBranchAsync
        (model: BranchModificationModel, cancellationToken: CancellationToken)
        : Task<ClientUnitResult> =
        let endpointPath, securityRequirement = Endpoints.Branches

        let endpointUrl, endpointSecurity =
            composeRelativeUrl endpointPath securityRequirement [] []

        transport.PostAsync<BranchModificationModel>(endpointUrl, endpointSecurity, model, cancellationToken)

    member _.updateBranchAsync
        (id: int64, model: BranchModificationModel, cancellationToken: CancellationToken)
        : Task<ClientUnitResult> =
        let endpointPath, securityRequirement = Endpoints.Branches

        let endpointUrl, endpointSecurity =
            composeRelativeUrl endpointPath securityRequirement [ UrlPart(string id) ] []

        transport.PutAsync<BranchModificationModel>(endpointUrl, endpointSecurity, model, cancellationToken)

    member _.deleteBranchAsync(id: int64, cancellationToken: CancellationToken) : Task<ClientUnitResult> =
        let endpointPath, securityRequirement = Endpoints.Branches

        let endpointUrl, endpointSecurity =
            composeRelativeUrl endpointPath securityRequirement [ UrlPart(string id) ] []

        transport.DeleteAsync(endpointUrl, endpointSecurity, cancellationToken)

    interface IBranchClient with
        member this.getBranchesAsync(query, cancellationToken) =
            this.getBranchesAsync (query, cancellationToken)

        member this.getBranchAsync(id, cancellationToken) =
            this.getBranchAsync (id, cancellationToken)

        member this.createBranchAsync(model, cancellationToken) =
            this.createBranchAsync (model, cancellationToken)

        member this.updateBranchAsync(id, model, cancellationToken) =
            this.updateBranchAsync (id, model, cancellationToken)

        member this.deleteBranchAsync(id, cancellationToken) =
            this.deleteBranchAsync (id, cancellationToken)
