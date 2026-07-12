package app.weeve.shared.domain.summary

import app.weeve.shared.SummaryConfigurationDTO
import app.weeve.shared.SummaryMutationDTO
import app.weeve.shared.SummaryRequestDTO

internal interface SummaryClient {
    suspend fun summarize(request: SummaryRequestDTO): SummaryMutationDTO
    suspend fun close()
}

internal fun interface SummaryClientFactory {
    fun create(configuration: SummaryConfigurationDTO): SummaryClient
}
